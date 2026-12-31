# Working with this fork

| Branch | What it is |
|---|---|
| `main` | An exact copy of [upstream](https://github.com/ffind-dev/pve-ups). Never commit here. |
| `dev` | `main` plus our changes. Installations are built from it. |
| anything else | One change, branched off `dev` and merged back into it. |

## Make a change

```bash
git switch dev && git switch -c my-change
# ... commit ...
scripts/test.sh
git switch dev && git merge my-change && git push
```

`scripts/test.sh` runs all tests the way CI does, in a container, in under two minutes after the
first time. It needs podman or docker. From a machine without them, such as the Mac:

```bash
scripts/test.sh --on dev4                       # everything, on dev4, with uncommitted changes
scripts/test.sh --on dev4 tests/test_auth.py    # one file first is quicker
```

Describe it in `CHANGELOG.fork.md`. Leave `CHANGELOG.md` and `__version__` to upstream; both
would conflict with every one of its releases.

After a change to the dependencies in `pyproject.toml`, also when it came from upstream:

```bash
uv lock && scripts/export-requirements.sh    # and commit uv.lock and deploy/requirements*.txt
```

Releases install from these files, and CI fails while they don't match.

## Take over upstream's changes

```bash
scripts/sync-upstream.sh          # --push also pushes main and the new branch
```

It moves `main` forward and merges it into a new `sync/...` branch made from `dev`. Look at the
result, run `scripts/test.sh`, then:

```bash
git switch dev && git merge --ff-only sync/<name> && git push
```

- On a conflict `dev` is untouched and the script says how to go on or give up.
- Through a pull request instead: base `dev`, and **"Create a merge commit"**. A squash makes git
  forget what was merged, and the next sync conflicts again.

## Release and install

A release is a tag on `dev`: upstream's version plus a fourth number that starts at 1 again with
every upstream version.

```bash
git switch dev && git tag v4.8.0.1 && git push origin v4.8.0.1
```

GitHub then builds the package, the installer and the Docker image. In the node shell of the
Proxmox VE host:

```bash
bash -c "$(curl -fsSL https://github.com/ketur/pve-ups/releases/latest/download/install.sh)"
```

For an update, download `pve-usv-<version>.tar.gz` from the
[releases of this fork](https://github.com/ketur/pve-ups/releases) and upload it under
**Settings → System**. "Check now" there looks at this fork too.

- **Never push all tags** (`git push --tags`). Upstream's tags would publish upstream's code as a
  release of this fork, without our changes.
- **A package from upstream, or the community-scripts.org installer,** also comes without them.
