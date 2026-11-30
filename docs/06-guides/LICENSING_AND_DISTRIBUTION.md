# Licensing & Distribution (MIT)

> This page is informational and **not legal advice**. If you are building a commercial product or distributing software, confirm your obligations with qualified counsel.

Reflaxe.Elixir is licensed under the **MIT License** (see [`LICENSE`](../../LICENSE)). Earlier releases through `v0.42.33` were licensed under GPL-3.0; on 2026-11-29 the sole copyright holder (Marcelo Serpa) relicensed project-owned code to MIT so generated applications and shipped runtime helpers can be used under permissive terms without a GPL runtime boundary.

## What is covered by MIT in this repo

All project-owned code in this repository is licensed under the MIT License, including:

- The compiler (`src/`)
- The target standard library, framework externs, and runtime helpers (`std/`)
- Mix integration and project tooling (`lib/`, `priv/`)
- Examples and documentation

## Third-party notices and boundaries

The repository and its release package also include or build on third-party permissive components whose notices remain intact:

- **Vendored Reflaxe framework:** MIT License in [`vendor/reflaxe/LICENSE`](../../vendor/reflaxe/LICENSE) (Copyright (c) 2022 SomeRanDev). The release archive verifier checks that both root `LICENSE` and `vendor/reflaxe/LICENSE` are present with their MIT notices.
- **Haxe Standard Library:** Selected target standard-library overrides retain the Haxe Standard Library MIT notice in their source headers.
- **External dependencies:** Haxe itself (`GPL-2.0-or-later` compiler with `MIT` standard library), Elixir/Phoenix/Ecto (typically `Apache-2.0` or `MIT`), and npm/Hex packages carry their own licenses.

## Generated applications and shipped runtime modules

The compiler translates application-owned Haxe source into `.ex` source files compiled by Mix. Generated applications can include:

- Application-owned code translated from your Haxe modules.
- Project-owned runtime or support modules originating from `std/` (MIT).
- Haxe Standard Library code under the MIT License.
- Small compiler-emitted support forms from `src/` (MIT).

Because project-owned compiler, `std/`, and Mix integration code are all licensed under MIT, shipping generated `.ex` modules or compiled BEAM releases in proprietary or open-source software only requires preserving applicable MIT copyright and permission notices (together with the licenses of your own dependencies such as Elixir, Phoenix, Ecto, and Hex packages).

## Ownership and 1.0 readiness record

- **Relicensing authority:** Git history shows Marcelo Serpa as the sole human copyright holder of project-owned commits prior to relicensing from GPL-3.0 to MIT.
- **Manifest consistency:** `LICENSE`, `haxelib.json`, `package.json`, `package-lock.json`, and `mix.exs` all declare `MIT`, and `scripts/release/verify-release-artifact.js` checks both root `LICENSE` (`MIT`) and `vendor/reflaxe/LICENSE` (`MIT`) plus `haxelib.json` `"license": "MIT"` on every release ZIP.
- **1.0 formal review:** `haxe.elixir.codex-0yn.4` tracks any final legal-counsel review of the 1.0 distribution and notice obligations before stable `1.0.0` approval.

Primary reference sources:

- [SPDX MIT License record](https://spdx.org/licenses/MIT.html)
- [Haxe 4.3.7 license](https://github.com/HaxeFoundation/haxe/blob/e0b355c6be312c1b17382603f018cf52522ec651/LICENSE)
- [Vendored Reflaxe baseline license](https://github.com/SomeRanDev/reflaxe/blob/430b4187a6bf4813cf618fc3a73ccf494a2ab9f5/LICENSE)

## Contributing

Contributions to this repository are accepted under the repository's MIT License (`LICENSE`).
