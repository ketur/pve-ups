#!/usr/bin/env bash
#
# Puts the version of a fork release into app/__init__.py, for the release build only:
#   scripts/stamp-version.sh v4.8.0.1
#
# The repository itself keeps upstream's version, so merging an upstream release never
# conflicts on that line. A fork release is upstream's version plus a fourth number;
# anything else is refused, above all one of upstream's own tags. See FORK.md.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

TAG="${1:?usage: stamp-version.sh v<upstream version>.<number>}"
BASE="$(sed -n 's/^__version__ = "\(.*\)"/\1/p' app/__init__.py)"
if [[ ! "$TAG" =~ ^v([0-9]+\.[0-9]+\.[0-9]+)\.[0-9]+$ || "${BASH_REMATCH[1]}" != "$BASE" ]]; then
  echo "Tag $TAG is not v$BASE.<number>: this code is based on upstream $BASE." >&2
  exit 1
fi
sed -i "s/^__version__ = .*/__version__ = \"${TAG#v}\"/" app/__init__.py
echo "Version: ${TAG#v}"
