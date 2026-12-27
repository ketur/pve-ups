#!/usr/bin/env bash
#
# Writes the versions and hashes in uv.lock to deploy/requirements*.txt, which the installer, the
# in-app update and the Docker image install from. Run it after every change to uv.lock; CI fails
# when the files differ. Needs uv.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

export_to() {  # <file> <uv export options...>
  local file="$1"; shift
  uv export --quiet --locked --no-emit-project --no-header "$@" --output-file "$file.tmp" >/dev/null
  { echo "# Generated from uv.lock by scripts/export-requirements.sh. Do not edit."; cat "$file.tmp"; } > "$file"
  rm "$file.tmp"
}
export_to deploy/requirements.txt --no-default-groups
export_to deploy/requirements-build.txt --only-group installer
