#!/bin/bash
# Runs on WebSupport with DIR set and the deployment script beside this file.
set -euo pipefail

exec bash "$(dirname "${BASH_SOURCE[0]}")/websupport-remote-deploy.sh" --restore-latest
