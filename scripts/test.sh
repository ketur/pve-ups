#!/usr/bin/env bash
#
# Runs the tests the way CI does, in a container: Python, uv and the packages in the versions CI
# uses, and a browser for tests/ui. Needs only podman or docker, on x86_64.
#
#   scripts/test.sh                             # everything
#   scripts/test.sh tests/test_auth.py -k code  # only this; the arguments go to pytest
#   scripts/test.sh --on dev4 [...]             # the same on another machine, over SSH
#
# Uncommitted changes are included. The first run takes a few minutes to build the image, and so
# does the first one after uv.lock, pyproject.toml or the versions in the CI file change.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

if [ "${1:-}" = --on ]; then
  host="${2:?--on needs a host}"; shift 2
  # Not `git archive`: .gitattributes keeps tests/ and scripts/ out of it. A deleted file that is
  # still in the index has to be left out, or tar stops. The two settings keep macOS metadata out.
  # shellcheck disable=SC2029  # the arguments are meant to be filled in here
  git ls-files -z --cached --others --exclude-standard \
    | while IFS= read -r -d '' f; do if [ -e "$f" ] || [ -L "$f" ]; then printf '%s\0' "$f"; fi; done \
    | COPYFILE_DISABLE=1 tar --no-xattrs --null -czf - -T - \
    | ssh "$host" "d=\$(mktemp -d) && trap 'rm -rf \"\$d\"' EXIT && tar -xzf - -C \"\$d\" \
        && \"\$d/scripts/test.sh\"$( [ $# -eq 0 ] || printf ' %q' "$@")"
  exit
fi

engine="$(command -v podman || command -v docker)" \
  || { echo "ERROR: needs podman or docker. On another machine: scripts/test.sh --on HOST" >&2; exit 1; }
ci=.github/workflows/ci.yml
uv_version="$(sed -n 's/^ *version: //p' "$ci" | head -1)"
uv_sha256="$(sed -n 's/^ *checksum: //p' "$ci" | head -1)"
python="$(sed -n 's/^ *python-version: "\(.*\)"/\1/p' "$ci" | head -1)"
containerfile="FROM docker.io/library/python:$python-slim
# libatomic1 is for the Node that Playwright brings along; --with-deps below doesn't install it.
RUN apt-get update -qq && apt-get install -y -qq --no-install-recommends curl ca-certificates git libatomic1
RUN curl -fsSL -o /tmp/uv.tgz https://github.com/astral-sh/uv/releases/download/$uv_version/uv-x86_64-unknown-linux-gnu.tar.gz \\
 && echo '$uv_sha256  /tmp/uv.tgz' | sha256sum -c - \\
 && tar -xzf /tmp/uv.tgz -C /usr/local/bin --strip-components=1 && rm /tmp/uv.tgz
ENV UV_PROJECT_ENVIRONMENT=/venv PLAYWRIGHT_BROWSERS_PATH=/browsers PATH=/venv/bin:/usr/local/bin:/usr/bin:/bin
WORKDIR /lock
COPY uv.lock pyproject.toml ./
RUN uv sync --quiet --no-cache --locked --no-install-project --extra dev --extra ui --group ci
RUN playwright install --with-deps --only-shell chromium >/dev/null && rm -rf /var/lib/apt/lists/*"
name=localhost/pve-ups-test
image="$name:$( { echo "$containerfile"; cat uv.lock pyproject.toml; } | sha256sum | cut -c1-12)"

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
if ! "$engine" image inspect "$image" >/dev/null 2>&1; then
  echo ">> building the test image, this takes a few minutes"
  mkdir "$tmp/context"; cp uv.lock pyproject.toml "$tmp/context"; echo "$containerfile" > "$tmp/Containerfile"
  "$engine" build --platform linux/amd64 -t "$image" -f "$tmp/Containerfile" "$tmp/context" >"$tmp/build.log" 2>&1 \
    || { cat "$tmp/build.log"; echo "ERROR: the test image did not build" >&2; exit 1; }
  # The images for older versions of the lockfile. One that is still in use stays.
  "$engine" images --format '{{.Repository}}:{{.Tag}}' "$name" | grep -vxF "$image" \
    | xargs -r "$engine" rmi >/dev/null 2>&1 || true
fi

# The source is mounted read-only, so a test can't change it.
user=(--user "$(id -u):$(id -g)"); case "$engine" in *podman) user=(--userns=keep-id) ;; esac
pytest() {
  "$engine" run --rm --platform linux/amd64 --init --shm-size 1g "${user[@]}" --security-opt label=disable \
    -v "$PWD:/w:ro" -w /w -e HOME=/tmp -e PYTHONPATH=/w -e PYTHONDONTWRITEBYTECODE=1 \
    "$image" pytest -q -p no:cacheprovider "$@"
}

if [ $# -gt 0 ]; then pytest "$@"; exit; fi

# Like CI: the browser tests in three parts, because one long run gets slower and slower.
names=(unit ui-0 ui-1 ui-2); jobs=()
pytest -n 2 --ignore=tests/ui >"$tmp/unit" 2>&1 & jobs+=($!)
for part in 0 1 2; do
  # shellcheck disable=SC2012,SC2046
  pytest -n 2 $(ls tests/ui/test_*.py | awk "NR % 3 == $part") >"$tmp/ui-$part" 2>&1 & jobs+=($!)
done
failed=0
for i in 0 1 2 3; do
  if wait "${jobs[$i]}"; then echo "ok      ${names[$i]}: $(tail -1 "$tmp/${names[$i]}")"
  else failed=1; echo "FAILED  ${names[$i]}"; cat "$tmp/${names[$i]}"; fi
done
exit "$failed"
