# Multi-model instance: in-process cross-version compare + GUI version selection

Date: 2026-05-29
Branch: `feature/multi-model-instance`

## Background

Agrammon currently runs **one model version per backend process**. The web GUI
switches versions by navigating the browser to a *different* backend instance
(`frontend/.../OptionMenu.js` does `window.location.assign(entry.url)`), routed
by URL via reverse proxy. Each version is its own process/systemd unit/port.

We want a **single instance that can load multiple model versions and run a
simulation with whichever version is selected** — primarily to enable
**in-process cross-version dataset comparison** (run the same inputs through two
versions and diff the outputs), and secondarily to let the GUI select the model
version without switching backends.

## Tradeoff being accepted

Serving all versions from one process means **all model versions run on one
backend code revision**. We give up the ability to pin an old model to the
backend build it was validated against. This is an accepted consequence.

## Shared foundation: `Agrammon::ModelRegistry`

Both features rest on one primitive: **resolve + run an arbitrary version
in-process**. The loader already supports this — `load-model-using-cache`
(`lib/Agrammon/ModelCache.rakumod`) compiles each version into a distinct
in-process compunit keyed by a hash of its `.nhd` files, and versions are laid
out as siblings under `model.path.parent/<version>/<model-top>` (the resolution
`get-outputs-for-rest` already uses).

`ModelRegistry` wraps this: given a version string, return the
`(model, technical-parameters, ui-web)` triple for that version, loading and
caching it on first use. The configured `Model.version` is the default.
- Compare asks the registry for **two** versions.
- The GUI asks for **one** (the selected one) per request.

Building the registry in Slice 1 means Slice 2 only changes *who* calls it and
*when* — not a rewrite.

## Selection model (drives Slice 2)

Two distinct notions, deliberately separated:

1. **Working version** — session-held, **defaults to the newest** available
   version. Governs the input form, editing, and the version new/edited datasets
   are tagged as. This is what today's switcher sets, except it updates the
   session in the *same* instance instead of navigating to another backend.

2. **Run version** — which model computes outputs for a given run. Normally
   equals the working version. To **reproduce a previous run**, the user selects
   an older run version; this is **compute-only and never re-tags or downgrades
   the stored dataset**. Compare = two run versions evaluated from the same
   stored inputs.

Use case mapping: a new version ships → it becomes the default working version →
everyone uses it going forward; older versions stay selectable purely to
recompute existing inputs.

Caveat on "reproduce": there are no input snapshots, so reproducing runs the
dataset's **current** inputs through the old model. Faithful only insofar as
inputs haven't changed since. Variables absent in the old version are ignored;
missing ones get the old model's defaults (existing convert/orange/hidden
behavior). `compatibleVersions` / promote-on-open loses its load-bearing role
for the GUI: the working version becomes the user's explicit choice rather than
a deployment constant.

---

## Slice 1 — registry + cross-version compare (REST)

Self-contained, unit-testable, deliverable. No GUI changes.

### Components
- **`lib/Agrammon/ModelRegistry.rakumod`** — resolve+cache `(model, technical,
  ui-web)` per version via `load-model-using-cache`; configured version is the
  default.
- **`lib/Agrammon/OutputFormatter/Compare.rakumod`** (pure, no DB):
  `compare-outputs(Model $a, Outputs $oa, Model $b, Outputs $ob, $language,
  @print-set?)` — walk both with the same flattening `output-as-text` uses
  (module / instance / output-name in `OutputFormatter/Text.rakumod`), align by
  fully-qualified key, return rows `%(key, label, value-a, value-b, delta,
  delta-rel, status)` where status ∈ `same | changed | only-a | only-b`. Plus
  `compare-as-json` (primary) and `compare-as-csv` serializers.
- **`Service.compare-dataset-versions($user, $dataset-name, $version-a,
  $version-b, :$language, :$technical-file, :$format)`** — resolve each version
  via the registry (own/undefined → default model); read inputs **twice** (one
  fresh copy per version, because `apply-defaults` mutates the input-dist); run
  each; `compare-outputs`; serialize.
- **Bug fix in `get-outputs-for-rest`** (`Service.rakumod`): it loads the
  selected `$model` but then runs `$!model` and formats with `$!model`. Make it
  use `$model` consistently — the "run the selected version" capability compare
  depends on.
- **REST endpoint `compareVersions`** in `share/agrammon.openapi` +
  `lib/Agrammon/Web/APIRoutes.rakumod`, mirroring `runModel`: multipart input +
  `versionA`/`versionB`/`format`/`language` → JSON (and CSV) diff.

### Scope (YAGNI)
Outputs only (inputs identical by construction); two versions; JSON + CSV out
(text/Excel deferred); in-process via existing ModelCache (no new cache layer);
GUI wiring deferred to Slice 2.

### Test workflow
1. Write tests first. `t/compare-outputs.rakutest` (pure, no DB): version A =
   `t/test-data/Models/run-test-multi`; version B = copied tree with one changed
   formula constant; assert unchanged → `delta 0 / same`, changed → correct
   delta / `changed`. Adapt `t/apiroutes.rakutest` + `t/webservice.rakutest` for
   the `get-outputs-for-rest` fix; add a DB-backed compare integration test
   (skipped under `AGRAMMON_UNIT_TEST`).
2. Run. The new compare test is **red** before implementation (expected TDD
   red); adapted existing tests stay green where behavior is unchanged.
3. Implement, re-run → green, commit.

---

## Slice 2 — GUI selectable models

Builds on the Slice 1 registry. Bigger surface, mostly DB-version threading +
frontend. Tests first per step.

### Backend
1. **De-singletonize `Service`** — `$!model`, `$!ui-web`,
   `%!technical-parameters` (bound once at construction) become per-request
   registry lookups keyed by the session working version.
2. **Thread the working version through the DB layer** — `agrammon-variant`
   (derived from the single configured `Model.version`) is passed to ~20 call
   sites across 19 dataset/tag methods in `Service`. Compute it per request from
   the **session working version** instead of from config. This is the bulk of
   the work.
3. **Transient run version** — `compare-dataset-versions` already does the
   two-version case; add the single-version "reproduce under older version"
   compute path (compute-only, no re-tag).
4. **Session state** — store working version in the Cro session; add a
   `set-version` endpoint; `get-cfg` reports available versions + the active
   working version (the `versions` block drops per-entry `url`).

### Frontend
5. **Switcher updates session, not origin** — `OptionMenu.__onVersionPick` calls
   the `set-version` endpoint and refreshes in place instead of
   `window.location.assign(entry.url)`. Keep the downgrade-confirm dialog.
6. **Rebuild + browser test** — `npx qx compile`, exercise switch + run +
   reproduce + (eventually) compare in a browser per CLAUDE.md.

### Risks / watch-items
- Memory: N resident model trees; cold-load latency on first use of a version.
- `compatibleVersions` / promote-on-open semantics shift — confirm desired
  behavior when opening a dataset whose stored version ≠ working version.
- Process isolation lost (the accepted tradeoff above).
