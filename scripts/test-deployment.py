#!/usr/bin/env python3
"""Exercise deployment and smoke checks on a local copy of the static export."""

import functools
from html.parser import HTMLParser
import http.server
import os
import re
from pathlib import Path
import subprocess
import tarfile
import tempfile
import threading
import unittest


ROOT = Path(__file__).resolve().parents[1]


class HomepageParser(HTMLParser):
    def __init__(self):
        super().__init__()
        self.in_contact_form = False
        self.fieldsets = []
        self.submit_buttons = []
        self.open_graph = {}

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag == "meta" and (name := attrs.get("property", "")).startswith("og:"):
            self.open_graph[name] = attrs.get("content")
        if tag == "form":
            self.in_contact_form = attrs.get("aria-label") == "Kontaktný formulár"
        elif self.in_contact_form and tag == "fieldset":
            self.fieldsets.append(attrs)
        elif self.in_contact_form and tag == "button" and attrs.get("type") == "submit":
            self.submit_buttons.append(attrs)

    def handle_endtag(self, tag):
        if tag == "form":
            self.in_contact_form = False


class HomepageTest(unittest.TestCase):
    def setUp(self):
        self.page = HomepageParser()
        self.page.feed((ROOT / "out/index.html").read_text(encoding="utf-8"))

    def test_static_export_cannot_submit_contact_data(self):
        for controls in (self.page.fieldsets, self.page.submit_buttons):
            self.assertTrue(controls)
            self.assertTrue(all("disabled" in attrs for attrs in controls))

    def test_homepage_has_complete_open_graph_metadata(self):
        metadata = self.page.open_graph
        self.assertTrue(metadata.get("og:title"))
        self.assertTrue(metadata.get("og:description"))
        self.assertEqual(metadata.get("og:type"), "website")
        self.assertEqual(metadata.get("og:url"), "https://arenibus.polascin.net/")
        self.assertEqual(metadata.get("og:image"), "https://arenibus.polascin.net/og-image.png")
        self.assertEqual(metadata.get("og:image:width"), "1200")
        self.assertEqual(metadata.get("og:image:height"), "630")


class StaticExportHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def end_headers(self):
        policy = "script-src 'self' 'unsafe-inline'" if self.command == "HEAD" else self.server.policy
        self.send_header("Content-Security-Policy", policy)
        super().end_headers()

    def do_GET(self):
        if self.path == "/" and self.server.retry_homepage:
            self.server.retry_homepage = False
            self.send_response_only(429)
            self.send_header("Content-Security-Policy", "script-src 'none'")
            http.server.SimpleHTTPRequestHandler.end_headers(self)
            self.wfile.write(b"Retry later")
            return
        if self.path == "/" and self.server.stale_homepage:
            self.send_response(200)
            self.end_headers()
            self.wfile.write((ROOT / "out/index.html").read_bytes() + b"<!-- other build -->")
            return
        super().do_GET()


class SmokeTest(unittest.TestCase):
    def test_navigation_access_is_limited_to_public_routes(self):
        export = ROOT / "out"
        rules = (export / ".htaccess").read_text()
        expression = rules.split('Require expr "%{REQUEST_URI} =~ m#', 1)[1].split('#"', 1)[0]
        names = rules.split('<FilesMatch "')[-1].split('"', 1)[0]
        for route in ("", "privacy/", "terms/", "security/"):
            page = route.replace("/", ".")
            for filename in ("index.txt", "__next._tree.txt", f"__next.{page}__PAGE__.txt"):
                self.assertTrue((export / route / filename).is_file())
                self.assertRegex(filename, names)
                self.assertRegex("/" + route + filename, expression)
        for path in ("/private/index.txt", "/data.txt", "/privacy/notes.txt",
                     "/privacy/__next.terms.__PAGE__.txt", "/other/__next._tree.txt"):
            self.assertNotRegex(path, expression)

    def test_real_export_and_false_positives(self):
        handler = functools.partial(StaticExportHandler, directory=ROOT / "out")
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
        worker = threading.Thread(target=server.serve_forever)
        worker.start()
        self.addCleanup(server.server_close)
        self.addCleanup(worker.join)
        self.addCleanup(server.shutdown)
        env = {
            **os.environ,
            "SMOKE_ORIGIN": f"http://127.0.0.1:{server.server_port}",
            "SMOKE_INITIAL_SLEEP": "0",
            "SMOKE_PATH_SLEEP": "0",
            "SMOKE_RETRY": "1",
            "SMOKE_RETRY_DELAY": "0",
        }
        cases = (
            (False, "script-src 'self' 'unsafe-inline'", 0, "homepage CSP passed"),
            (True, "script-src 'self' 'unsafe-inline'", 1, "/ differs from the static export"),
            (False, "script-src 'self'; style-src 'unsafe-inline'", 1, "CSP must include"),
            (False, "script-src 'unsafe-inline'; style-src 'self', script-src 'self'", 1,
             "CSP must include"),
            (False, "script-src 'unsafe-inline'; script-src-elem 'self'", 1, "CSP must include"),
        )
        for stale, policy, status, message in cases:
            with self.subTest(stale=stale, policy=policy):
                server.stale_homepage = stale
                server.policy = policy
                server.retry_homepage = status == 0
                result = subprocess.run(
                    ["bash", ROOT / "scripts/smoke-live.sh"],
                    env=env, capture_output=True, text=True, timeout=20,
                )
                self.assertEqual(result.returncode, status, result.stdout + result.stderr)
                self.assertIn(message, result.stdout)


class DeploymentTest(unittest.TestCase):
    def test_ssh_retry_sends_the_same_complete_archive(self):
        with tempfile.TemporaryDirectory(dir=ROOT, prefix=".audit-test-") as directory:
            commands = Path(directory)
            ssh = commands / "ssh"
            ssh.write_text(
                '#!/bin/bash\n'
                'first="$(dirname "$0")/first.tar.gz"\n'
                'if [[ ! -e "$first" ]]; then cat > "$first"; exit 255; fi\n'
                'cmp -- "$first" -\n'
            )
            sleep = commands / "sleep"
            sleep.write_text("#!/bin/bash\nexit 0\n")
            for command in (ssh, sleep):
                command.chmod(0o755)

            result = subprocess.run(
                ["bash", ROOT / "scripts/websupport-push.sh", "websupport", "", "/unused"],
                env={**os.environ, "PATH": f"{commands}:{os.environ['PATH']}"},
                capture_output=True, timeout=10,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn(b"Deploy succeeded on attempt 2", result.stdout)
            with tarfile.open(commands / "first.tar.gz") as archive:
                self.assertEqual(
                    archive.extractfile("./index.html").read(),
                    (ROOT / "out/index.html").read_bytes(),
                )
                self.assertIn("./.htaccess", archive.getnames())

    def test_failed_archive_creation_does_not_contact_websupport(self):
        with tempfile.TemporaryDirectory(dir=ROOT, prefix=".audit-test-") as directory:
            commands = Path(directory)
            stubs = {
                "tar": "printf 'partial archive'; exit 2",
                "ssh": 'touch "$(dirname "$0")/ssh-called"; cat >/dev/null',
                "sleep": "exit 0",
            }
            for name, body in stubs.items():
                command = commands / name
                command.write_text(f"#!/bin/bash\n{body}\n")
                command.chmod(0o755)

            result = subprocess.run(
                ["bash", ROOT / "scripts/websupport-push.sh", "websupport", "", "/unused"],
                env={**os.environ, "PATH": f"{commands}:{os.environ['PATH']}"},
                capture_output=True, timeout=10,
            )
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse((commands / "ssh-called").exists())
            self.assertIn(b"Unable to create deployment archive", result.stderr)

    def test_target_and_archive_guards(self):
        with tempfile.TemporaryDirectory(dir=ROOT, prefix=".audit-test-") as directory:
            scratch = Path(directory)
            home, live = scratch / "home", scratch / "live"
            home.mkdir()
            live.mkdir()
            script = ROOT / "scripts/websupport-remote-deploy.sh"
            def invoke(target, payload=b""):
                return subprocess.run(
                    ["bash", script], input=payload, capture_output=True, timeout=10,
                    env={**os.environ, "HOME": str(home), "DIR": str(target)},
                )
            for target in (home, scratch, ""):
                self.assertEqual(invoke(target).returncode, 2)
            (live / "index.html").write_text("unchanged")
            export = scratch / "export"
            export.mkdir()
            (export / ".htaccess").write_text("test")
            (export / "index.html").symlink_to(".htaccess")
            archive = scratch / "export.tar.gz"
            with tarfile.open(archive, "w:gz") as output:
                output.add(export, arcname=".")
            result = invoke(live, archive.read_bytes())
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual((live / "index.html").read_text(), "unchanged")
            self.assertFalse(list(live.glob(".incoming.*")))

    def test_deploy_and_restore_share_transaction_and_backup_rules(self):
        with tempfile.TemporaryDirectory(dir=ROOT, prefix=".audit-test-") as directory:
            scratch = Path(directory)
            home = scratch / "home"
            live = scratch / "live"
            commands = scratch / "bin"
            for path in (home, live, commands):
                path.mkdir()
            old_files = {
                ".htaccess": "old configuration",
                "index.html": "old homepage",
                "old-only.txt": "old asset",
            }
            for name, content in old_files.items():
                (live / name).write_text(content)

            failing_mv = commands / "mv"
            failing_mv.write_text(
                '#!/bin/bash\n'
                'if [[ "$3" == */.incoming.*/index.html ]]; then exit 70; fi\n'
                'exec /bin/mv "$@"\n'
            )
            failing_mv.chmod(0o755)
            archive = scratch / "export.tar.gz"
            with tarfile.open(archive, "w:gz") as output:
                output.add(ROOT / "out", arcname=".")

            base_env = {**os.environ, "HOME": str(home), "DIR": str(live)}
            backup_dir = home / "arenibus-backups"
            deploy_script = ROOT / "scripts/websupport-remote-deploy.sh"
            restore_script = ROOT / "scripts/websupport-restore-latest.sh"
            export_index = (ROOT / "out/index.html").read_bytes()

            def run(script, inject_failure=False, stream=None):
                env = dict(base_env)
                if inject_failure:
                    env["PATH"] = f"{commands}:{env['PATH']}"
                return subprocess.run(
                    ["bash", script], env=env, stdin=stream, capture_output=True, timeout=30,
                )

            no_backup = run(restore_script)
            self.assertEqual(no_backup.returncode, 1)
            self.assertIn(b"No backup found", no_backup.stderr)

            for inject_failure in (True, False):
                with archive.open("rb") as stream:
                    result = run(deploy_script, inject_failure, stream)
                self.assertEqual(result.returncode, 70 if inject_failure else 0, result.stderr)
                self.assertFalse(list(live.glob(".previous.*")))
                self.assertFalse(list(live.glob(".incoming.*")))
                if inject_failure:
                    self.assertEqual(
                        {path.name: path.read_text() for path in live.iterdir()}, old_files,
                    )
                    self.assertFalse(list(backup_dir.glob("backup_*.tar.gz")))
                else:
                    self.assertEqual((live / "index.html").read_bytes(), export_index)
                    self.assertFalse((live / "old-only.txt").exists())

            self.assertEqual(len(list(backup_dir.glob("backup_*.tar.gz"))), 1)
            (backup_dir / ".pending_backup_interrupted.tar.gz").write_bytes(b"partial")

            recovery_dir = live / ".previous.interrupted"
            recovery_dir.mkdir()
            blocked = run(restore_script)
            self.assertEqual(blocked.returncode, 1)
            self.assertIn(b"Previous deployment staging remains", blocked.stderr)
            recovery_dir.rmdir()

            failed_restore = run(restore_script, inject_failure=True)
            self.assertEqual(failed_restore.returncode, 70, failed_restore.stderr)
            self.assertEqual((live / "index.html").read_bytes(), export_index)
            self.assertEqual(len(list(backup_dir.glob("backup_*.tar.gz"))), 1)
            self.assertFalse(list(live.glob(".previous.*")))

            restore = run(restore_script)
            self.assertEqual(restore.returncode, 0, restore.stderr)
            self.assertEqual({path.name: path.read_text() for path in live.iterdir()}, old_files)
            self.assertEqual(len(list(backup_dir.glob("backup_*.tar.gz"))), 2)

            for attempt in range(4):
                result = run(restore_script)
                self.assertEqual(result.returncode, 0, result.stderr)
                expected = export_index if attempt % 2 == 0 else b"old homepage"
                self.assertEqual((live / "index.html").read_bytes(), expected)
            self.assertEqual(len(list(backup_dir.glob("backup_*.tar.gz"))), 5)


if __name__ == "__main__":
    unittest.main()
