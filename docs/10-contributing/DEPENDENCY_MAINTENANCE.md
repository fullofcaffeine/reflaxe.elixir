# Keeping Dependencies and Security Tools Current

This page says who reviews third-party updates, when that review happens, and how a program downloaded
by continuous integration (CI) is checked before it runs. It covers repository maintenance; it is not
a promise that dependency databases or scanners find every vulnerability.

## Owner And Schedule

The repository owner, `@fullofcaffeine`, owns the review. Another maintainer may perform it when the
handoff is recorded in a tracked issue.

Review dependencies during the first seven calendar days of every month and again before choosing the
build that may become a stable release. Review a new high- or critical-severity security alert promptly
rather than waiting for the monthly window. The project does not currently promise a formal response
time; see the [Security Policy](../../SECURITY.md).

## What The Review Covers

- GitHub Actions used by every workflow;
- the Gitleaks binary downloaded by CI;
- root npm and Mix dependencies;
- the todo app's npm and Mix dependencies;
- checked-in runnable examples and their `mix.lock` files; and
- pinned Haxe/lix tooling that affects builds or release packages.

Dependabot lists the relevant package systems, but its automatic pull requests remain disabled with
`open-pull-requests-limit: 0`. This is deliberate: Haxe, Elixir/OTP, Phoenix, and Node changes often
need coordinated compatibility testing. GitHub alerts and checked-in lock files provide the inventory;
maintainers prepare focused, reviewable updates instead of accepting broad automatic changes.

## Monthly Checklist

1. Review GitHub dependency and security alerts plus upstream release notes for pinned Actions,
   Gitleaks, Haxe/lix, Elixir/OTP, and Phoenix.
2. Run the repository security-alert checks:

   ```bash
   npm run audit:npm-high
   mix hex.audit
   npm run audit:examples-hex
   ```

3. Use `npm outdated` and `mix hex.outdated` to find available updates. These commands report age;
   they do not prove an update is compatible or security-relevant.
4. Update one related dependency group at a time, commit its lockfile changes, and run the affected
   compiler, package, example, and runtime checks.
5. If an update is deferred, record the reason, affected versions, known exposure, and next review
   date in a tracked issue. Never add a broad advisory ignore merely to make CI green.

`npm run audit:npm-high` fails on every high- or critical-severity finding except one narrowly pinned,
time-bounded acknowledgement for bundled `tar@7.5.22` tracked in `haxe.elixir.codex-4oph`:

- **Advisories**: The 23 `node-tar` advisories reported on `tar@7.5.22` (22 high and 1 moderate
  attached to the high-severity `tar` node: `GHSA-25mm-r35j-6hgm`, `GHSA-mhqm-9wj8-w7r4`,
  `GHSA-jmj2-9c5q-vw73`, `GHSA-hqgx-p3r3-2cfg`, `GHSA-gvrf-jx37-rjv5`, `GHSA-6wwr-g865-f46r`,
  `GHSA-4pf9-5fpx-xmr6`, `GHSA-3wwj-8j6r-q339`, `GHSA-98v3-7xjr-fg83`, `GHSA-wpwg-r92p-fjjh`,
  `GHSA-rgjp-p5j7-w36x`, `GHSA-qv2w-fc3h-pm27`, `GHSA-p96f-8xj2-g85p`, `GHSA-mpg7-vg3p-wc3m`,
  `GHSA-ffhw-4r4q-5cwv`, `GHSA-7c32-79xj-j3jp`, `GHSA-72fp-85cc-g945`, `GHSA-ph3c-p786-j4rp`,
  `GHSA-xm6h-2993-3ch9`, `GHSA-9hmx-4f52-v64x`, `GHSA-9239-v992-p74f`, `GHSA-5qxq-cgm8-6j7r`,
  and `GHSA-343g-5v7x-x325`).
- **Affected lockfile entry**: `node_modules/npm/node_modules/tar` at `7.5.22` (`dev: true`,
  `inBundle: true`), bundled inside `npm@11.21.2` via `semantic-release@25.0.6 -> @semantic-release/npm@13.1.5`.
- **Why it is deferred**: 22 of the 23 advisories are fixed upstream only in the breaking major
  `tar@8.0.0`/`8.0.2`, while `GHSA-ph3c-p786-j4rp` is fixed in `tar@7.5.24`. Upstream `npm@11.21.3`
  still bundles `tar@7.5.22` inside its tarball (`inBundle: true`, not overrideable via npm
  `overrides`), and `npm@12.2.3` / `pacote@22.0.2` still depend on `tar@^7.x` (`pacote` fails against
  `tar@8.x`). Downgrading below `7.5.22` is not a real fix and is avoided.
- **Reachability and scope**: `release.config.js` does not configure or run `@semantic-release/npm`
  (releases publish Haxelib archives to GitHub Releases through `@semantic-release/github`). Neither the
  shipped Haxelib package (`dist/reflaxe.elixir.zip`), nor the Haxe/Elixir runtime, nor the checked-in
  example lockfiles (`examples/*`, `tools/vscode-hxx`), nor generated project `package.json` files
  (`lix` and `nodemon` dev dependencies) include `tar` or `semantic-release`.
- **Expiry and fail-closed enforcement**: The exception expires at `2026-12-31 00:00 UTC` (the gate fails
  on `2026-12-31` and later). `scripts/ci/audit-npm-high.mjs` also fails immediately if the advisory
  metadata, locked version, `dev: true` or `inBundle: true` flags, or affected node paths change, if any
  other high, critical, or malformed finding appears, or if the exception becomes stale after upstream
  updates.

## Updating Gitleaks Safely

CI installs Gitleaks through
[`scripts/ci/install-gitleaks.sh`](../../scripts/ci/install-gitleaks.sh). That script stores the exact
version and reviewed SHA-256 fingerprint for the Linux x64 archive. A SHA-256 fingerprint is a
cryptographic checksum: changing the downloaded bytes changes the value and makes installation fail.

To update it:

1. Review the official upstream release notes and release tag.
2. Read the fingerprint for `gitleaks_<version>_linux_x64.tar.gz` from that release's checksum file.
   Download the archive separately, calculate its SHA-256, and confirm that the two values match.
3. Change the version and digest together in the installer.
4. Run `npm run test:security-tool-provenance`.
5. Let the CI secret-scan job download the real archive and verify it before extraction or execution.

The hard-coded fingerprint detects substituted or changed release bytes after review. It cannot prove
that the upstream build process or GitHub itself is safe, so maintainers still have to trust both.
