#!/usr/bin/env bash
# Installs the app into its virtualenv, with exactly the packages in requirements*.txt: pip refuses
# any other version, and any file whose hash differs. Used by setup-in-container.sh and by the
# update in pve-usv-agent.sh. The Dockerfile does the same for the image.
#
# Usage: install-app.sh [<app dir>]
set -euo pipefail

APP_DIR="${1:-/opt/pve-usv}"
PIP="$APP_DIR/venv/bin/pip"

# pip itself and setuptools first. With them the app is built without downloading anything else.
"$PIP" install --quiet --require-hashes -r "$APP_DIR/deploy/requirements-build.txt"
"$PIP" install --quiet --require-hashes -r "$APP_DIR/deploy/requirements.txt"
"$PIP" install --quiet --no-deps --no-build-isolation "$APP_DIR"
