# Changelog of this fork

What `ketur/pve-ups` changes on top of the upstream release it is named after: 4.8.0.1 is
upstream's 4.8.0 plus everything below. Upstream's own changes are in `CHANGELOG.md`, which
stays untouched here so that merging it never conflicts. See `FORK.md`.

## [Unreleased]

### Changed
- CI scans the dependencies for malware and known vulnerabilities, on every push and once a day,
  and tests with the versions in `uv.lock`. `osv-scanner.toml` lists the accepted findings.
- `uv.lock` is up to date again, with fixed versions of anyio, certifi and pyasn1. uv takes in no
  release younger than a week.
- CI runs the tests in parallel, and a release builds the Docker image for every platform on a
  runner of its own. The image for 32-bit ARM is compiled with a native cross compiler instead of
  an emulated one.

## [4.8.0.1]

After this update everyone has to sign in once more: sessions from before it are no longer valid.

### Security
- **The first password needs a setup code.** Until one was set, every endpoint was open, the
  update upload included, so whoever reached a fresh appliance first could take it over. The
  installer prints the code; it is also in `/var/lib/pve-usv/setup-code` and in the log. All other
  protected endpoints now stay closed until a password is set. Appliances with a password are not
  affected.
- **Guessing passwords is slowed down**: after five wrong attempts an address has to wait, up to a
  minute per attempt (HTTP 429). The check no longer runs on the loop that polls the UPS devices,
  where many attempts at once could delay it.
- **Signing out ends the session on the server too**, also across a restart, and changing the
  password ends every other session. Before, a copied cookie stayed valid for up to eight hours.

### Changed
- Installer, update check, manuals and Docker image point to the releases of this fork.
