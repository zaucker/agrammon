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

## Next steps (not done)

1. **Playwright e2e for the version selector** (the remaining task #7).
   - Harness: `TODO/test/playwright/` (`@playwright/test` + `tests/qx.js`
     `qi/qI/qtr` locators, `tests/agrammonTesting.js`). `playwright.config.js`
     has `headless: false` → set `true` for headless/CI runs here.
   - Flow: start `./runSingle7.sh`; log in (try `fritz.zaucker@oetiker.ch /
     test12` on the dev DB — verify the login exists); open the Options menu →
     "Set model version ..." submenu → pick `6.5.2` → accept the downgrade
     dialog → expect a reload and the active version now `6.5.2` (e.g. menu
     title / a fresh `get_cfg`). Use generous timeouts for the cold load.
   - Add spec at `TODO/test/playwright/tests/version-switch.spec.js`.
   - **Not yet run in a browser** — do not claim the UI works until it is.
2. **Faster backend sanity (optional)**: with the server up, `get_cfg`
   (anonymous session) should report `version: 7.0.0` + the versions list;
   then auth for a session cookie, `POST /set_version {version:'6.5.2'}`, and a
   second `get_cfg` should report `6.5.2`.
3. **Consistency follow-up**: symlinks are interim. The agreed direction is
   consistent version-named model directories — eventually rename
   `version6.5.2 → 6.5.2` etc. and update `runSingle*.sh` /
   `etc/agrammon.single*.yaml` CLI model args (currently `version7.0.0/End.nhd`).
   Note the old test cfg uses version `6.0` with dir `version6` (no symlink yet).

## Watch-items

- **Session persistence**: `set_version` mutates the `SessionUser`; relies on
  `Cro::HTTP::Session::Pg` re-serializing on mutation (same path as `auth`).
  Confirm in the e2e that the selection survives the reload.
- **compatibleVersions direction**: `single7.yaml` declares `[6.5.2]` only.
  Mutual compat (memory: two-instance setup had both directions) may be wanted
  so reproduce works in both directions; confirm intended direction.
- `get-outputs-for-rest` still resolves its version via its own `child-secure`
  path rather than the registry — works, could be unified later.
