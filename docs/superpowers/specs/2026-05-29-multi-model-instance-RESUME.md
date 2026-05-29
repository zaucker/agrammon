# RESUME — multi-model instance (compare + GUI version selection)

Handoff snapshot, 2026-05-29. Pairs with the design doc
`2026-05-29-multi-model-instance-design.md` in this directory.

Branch: **`feature/multi-model-instance`** (9 commits ahead of `main`).
Always run raku/prove6 with `PERL5LIB=Inline/perl5`.

## Decision in force (Model 2, as clarified)

**Single active version.** The user's selected version (session
`SessionUser.working-version`, default = deployment newest) drives the dataset
list, the input form, reads, computed outputs, and is the promote target.
- **Reads are non-destructive**: a dataset stored at a compatible version is
  found via `dataset_version = ANY(active + compat)` WITHOUT re-tagging, so
  opening to view/reproduce never mutates it.
- **Promote-on-write**: the first write (any mutator) promotes the dataset to
  the active version; idempotent (once per dataset per active version).

## Done, committed, and verified

**Slice 1 — cross-version compare over REST**
- `lib/Agrammon/OutputFormatter/Compare.rakumod` (compare-outputs + JSON/CSV).
- `lib/Agrammon/ModelRegistry.rakumod` (resolve+cache version → model / ui-web;
  injectable loader; prod uses `load-model-using-cache`).
- `Service.compare-versions-for-rest` + `POST /compare` (openapi `compareVersions`).
- Fixed latent bug: `get-outputs-for-rest` loaded `$model` but ran/formatted
  `$!model`; now uses the selected `$model`.
- Tests: `t/compare-outputs`, `t/model-registry`, `t/compare-service`
  (real two-version run in one process), `t/apiroutes`.

**Slice 2 backend**
- Active version threaded through Service: `!active-version`, `!variant-for`,
  `!model-for`, `!ui-web-for`; DB variant + model/ui-web/technical resolved per
  active version. `get-input-variables` takes an optional user.
- `OutputsCache` keyed by `(user, dataset, version)`.
- Promote-on-write + relaxed reads in `Agrammon::DB::Dataset` (`load` no longer
  promotes; `store-input` and the other mutators call `!ensure-version-match`
  first) and `Agrammon::DataSource::DB.read`.
- `Service.set-version` (validates against configured versions) + version-aware
  `get-cfg`; `POST /set_version` route; `get_cfg` is now session-aware.
- Tests: `t/dataset-promote` (promote + non-destructive read, real DB),
  `t/service-version`, `t/outputs-cache`, `t/routes-application`,
  `t/sessionuser-version`. Regression: `t/webservice` (54) + `t/dataset` green.

**Slice 2 frontend**
- `frontend/source/class/agrammon/ui/menu/OptionMenu.js`: version pick now
  POSTs `set_version` and `window.location.reload()` instead of navigating to a
  per-version backend URL. Keeps the downgrade-confirm dialog. Compiles clean
  (`npx qx compile`, source target → `frontend/compiled/source`).

**Model dirs**
- `share/Models/6.5.2 -> version6.5.2`, `share/Models/7.0.0 -> version7.0.0`
  (committed) so the registry resolves semantic versions to model dirs.

## Environment state

- **Test DB**: `make db-start` → container `agrammon-postgres` :55432
  (`agrammon_test`). Used by DB tests via `AGRAMMON_CFG=t/test-data/agrammon.cfg.yaml`.
- **Dev DB**: `agrammon-dev-db` :55433 (persistent).
- **Multi-version single instance**: `./runSingle7.sh` → port 20002, dev DB
  :55433, `SOURCE_MODE=1` serving `frontend/compiled/source`, config
  `etc/agrammon.single7.yaml` (already lists `Versions: 7.0.0, 6.5.2`,
  `compatibleVersions: [6.5.2]`). A backgrounded instance from this session will
  NOT survive — restart it. Default model loads ~30–60s; first switch to 6.5.2
  triggers a cold in-process load of that version (also ~30–60s).

## Done since this snapshot

**Playwright e2e for the version selector (task #7) — DONE, browser-verified.**
- Harness moved `TODO/test/playwright/` → **`test/playwright/`**; upgraded
  `@playwright/test` 1.16.3 → 1.60 (1.16 broke under modern Chromium + strict
  mode). Root `playwright.config.js` (was nested under `tests/`, where
  Playwright never auto-loads it): `headless: true`, `baseURL`
  (`AGRAMMON_URL`, default `:20002`), generous cold-load timeouts (test 180s /
  expect 90s), serial.
- `tests/agrammonTesting.js`: `startAgrammon` now uses `baseURL` (was a
  hard-coded `:20000`) and is awaited; added env-configurable `login` +
  `closeDatasets` helpers (defaults `test@agrammon.ch` / `agrammon` — the
  seeded dev user; the doc's `fritz/test12` does not exist on the dev DB).
  Fixed a strict-mode crash (implicit-global `qtc`). Other specs refactored to
  the helpers; `datasets`/`input` still need seeded datasets (out of scope).
- New `tests/version-switch.spec.js`: login → close Datasets → Options → "Set
  model version ..." → 6.5.2 → downgrade-confirm OK → reload → asserts
  `Info.getVersion()` polls 7.0.0 (baseline, **fresh session = newest**) then
  6.5.2 after reload (**session persisted**), and the submenu marks 6.5.2
  disabled / 7.0.0 enabled. Green warm (~8s) and survives cold load.
- **Frontend object-ids added/fixed** (all needed for stable selectors; source
  target only): `MainMenu` registers `OptionsButton` + `Options`; `OptionMenu`
  registers `VersionButton` + `Versions` + per-version entries
  (`Menu/Options/Versions/<ver>`). Fixed a latent bug shared by `Confirm`
  (`Confirm/OkButton`) and `FileMenu` (`Menu/File/LogoutButton`): both
  registered ids in an `appear` listener, which fires *after* the widget
  renders, so `data-qx-object-id` was never materialized. Moved registration
  before first render. **Requires `npx qx compile --target=source` + a server
  restart** to take effect. (Discovered the `datasets`/`loginLogout` specs were
  already broken by this same bug.)

Backend sanity also confirmed: anonymous `get_cfg` → `7.0.0` + versions list.

## Next steps (not done)

1. **Consistency follow-up**: symlinks are interim. The agreed direction is
   consistent version-named model directories — eventually rename
   `version6.5.2 → 6.5.2` etc. and update `runSingle*.sh` /
   `etc/agrammon.single*.yaml` CLI model args (currently `version7.0.0/End.nhd`).
   Note the old test cfg uses version `6.0` with dir `version6` (no symlink yet).

## Watch-items

- **Session persistence**: `set_version` mutates the `SessionUser`; relies on
  `Cro::HTTP::Session::Pg` re-serializing on mutation (same path as `auth`).
  **Confirmed** by `version-switch.spec.js`: the selection survives the reload
  (the post-reload `get_cfg` reports 6.5.2 with nothing carried client-side).
- **compatibleVersions direction**: `single7.yaml` declares `[6.5.2]` only.
  Mutual compat (memory: two-instance setup had both directions) may be wanted
  so reproduce works in both directions; confirm intended direction.
- `get-outputs-for-rest` still resolves its version via its own `child-secure`
  path rather than the registry — works, could be unified later.
