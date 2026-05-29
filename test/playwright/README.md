# Playwright end-to-end tests

Browser-level tests for the Agrammon Qooxdoo frontend.

## Prerequisites

- A running Agrammon instance serving the **source** frontend target
  (`frontend/compiled/source`, i.e. started with `SOURCE_MODE=1`). The
  `data-qx-object-id` attributes the tests select on are only emitted by the
  source target.
- The model(s) the tests exercise must be reachable by that instance.
- Node dependencies installed: `npm install` (Playwright 1.60+; the matching
  Chromium build is used from the shared `~/.cache/ms-playwright`).

### version-switch.spec.js

Needs the multi-version single-farm instance from the repo root:

```bash
./runSingle7.sh        # port 20002, dev DB :55433, serves Versions 7.0.0 + 6.5.2
```

The first switch to 6.5.2 cold-loads that model in-process (~30-60s on a fresh
`~/.agrammon/.precomp`); the timeouts in `playwright.config.js` allow for it.

## Running

```bash
cd test/playwright
npm install            # first time only
npm test               # all specs
npx playwright test version-switch.spec.js     # one spec
npx playwright test --headed                   # watch it run
```

## Configuration

- `AGRAMMON_URL`      — instance under test (default `http://localhost:20002`).
- `AGRAMMON_USER`     — login (default `test@agrammon.ch`, the seeded dev user).
- `AGRAMMON_PASSWORD` — password (default `agrammon`, set via
  `AGRAMMON_DEV_PASSWORD` at dev-DB init).

## Notes

- `tests/qx.js` / `tests/agrammonTesting.js` hold the Qooxdoo selector helpers
  (`qi`/`qI`/`qtr`/`qtc`) and the shared `login` / `closeDatasets` helpers.
- Selectors target `data-qx-object-id`. When adding test hooks to new widgets,
  register the object id **before** the widget first renders (e.g. in
  `construct`, not in an `appear` listener) — the attribute is materialized at
  render time from the id set at that moment.
- `datasets.spec.js` / `input.spec.js` depend on specific seeded datasets and
  are not part of the version-switch verification.
