This is a [Next.js](https://nextjs.org) project bootstrapped with [`create-next-app`](https://nextjs.org/docs/app/api-reference/cli/create-next-app).

## Getting Started

First, run the development server:

```bash
npm run dev
# or
yarn dev
# or
pnpm dev
# or
bun dev
```

Open [http://localhost:3000](http://localhost:3000) with your browser to see the result.

You can start editing the page by modifying `app/page.tsx`. The page auto-updates as you edit the file.

The static export uses Source Sans 3 via `next/font`.

## Learn More

To learn more about Next.js, take a look at the following resources:

- [Next.js Documentation](https://nextjs.org/docs) - learn about Next.js features and API.
- [Learn Next.js](https://nextjs.org/learn) - an interactive Next.js tutorial.

You can check out [the Next.js GitHub repository](https://github.com/vercel/next.js) - your feedback and contributions are welcome!

## Verify the WebSupport deployment

Run the same build and validation steps locally before publishing.

```bash
npm ci
npm run lint
npm run check:contrast
npm run build
npm run check:links
python3 scripts/test-deployment.py
```

After installing dependencies, `bash deploy.sh --check` runs the validation sequence on Linux. The Python test uses the real `out/` export and a disposable local destination. It verifies that a local archive failure prevents any upload, exercises rollback during publication and manual restore, and checks that the live smoke script catches a different build with the same demo version and a CSP that blocks hydration.

After changes to analytics consent or the footer, serve the export with `npm start -- --listen 4173` and run the browser regression with Playwright CLI. The test substitutes an empty response for the analytics script and verifies settings, keyboard focus and consent after client navigation.

```bash
playwright-cli --session arenibus-check open http://127.0.0.1:4173/ --browser chromium
playwright-cli --session arenibus-check run-code --filename scripts/test-analytics-navigation.js
playwright-cli --session arenibus-check close
```

The existing GitHub Actions workflow runs on pushes to `main` or by manual dispatch. It uses repository SSH secrets to publish `out/` to WebSupport, then records the live smoke result in the run log. The Linux WebSupport script uses `flock` and GNU `tar` and `mv`. Backups are retained in the hosting account's `arenibus-backups` directory. If rollback cannot finish, the script retains recovery files and blocks another swap until the operator inspects them.

`bash deploy.sh` runs the same local checks, publishes over the `websupport` SSH alias and runs the live smoke check. The upload starts once local archive creation succeeds. SSH retries send the same archive. For a deliberate restore, run `scripts/websupport-remote-deploy.sh --restore-latest` on WebSupport with `DIR` set to the site directory. Restore uses the same lock and backs up the site it replaces. After a successful swap, the five latest backups are kept. Unfinished archives are hidden from restore.

After publication, run `bash scripts/smoke-live.sh` from the exact export used for deployment. The check compares response bodies byte for byte and validates the CSP on the successful homepage GET. To inspect the published site without comparing files against the local export, use `SMOKE_CHECK_EXPORT=0 bash scripts/smoke-live.sh`. This still checks the demo version in `lib/site.ts`.
