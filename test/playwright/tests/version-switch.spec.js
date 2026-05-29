const { login, closeDatasets, qi, test, expect } = require('./agrammonTesting');

// End-to-end test for the in-instance model-version switcher.
//
// A single backend (runSingle7.sh, port 20002) serves both 7.0.0 (active by
// default) and 6.5.2. Picking 6.5.2 from Options -> "Set model version ..."
// POSTs set_version (storing the working version in the server-side session)
// and reloads the page. After the reload the app must report 6.5.2 as the
// active version purely from the session — proving the selection persisted.
//
// The first switch to 6.5.2 cold-loads that model in-process (~30-60s); the
// generous timeouts live in playwright.config.js.

const ACTIVE  = '7.0.0';   // Model.version of this instance (default working version)
const TARGET  = '6.5.2';   // older sibling version we switch to

const versionEntry = v => qi(`Menu/Options/Versions/${v}`);

// Read the version the running app currently considers active, straight from
// the Info singleton (populated from get_cfg on every page load).
const activeVersion = page =>
    page.evaluate(() => agrammon.Info.getInstance().getVersion());

// The English GUI title, which the backend builds from GUI.title with the
// %VERSION% placeholder replaced by the active model version.
const activeTitleEn = page =>
    page.evaluate(() => agrammon.Info.getInstance().getTitle().en);

async function openVersionMenu(page) {
    await page.click(qi('Menu/OptionsButton'));
    await expect(page.locator(qi('Menu/Options'))).toBeVisible();
    // The submenu opens on hover of its parent button.
    await page.hover(qi('Menu/Options/VersionButton'));
    await expect(page.locator(qi('Menu/Options/Versions'))).toBeVisible();
}

test('switch model version 7.0.0 -> 6.5.2 and persist across reload', async ({ page }) => {
    await login(page);

    // Baseline: this instance starts on the newest version, and the title
    // carries that version (GUI.title %VERSION% substitution).
    await expect.poll(() => activeVersion(page)).toBe(ACTIVE);
    expect(await activeTitleEn(page)).toContain(ACTIVE);

    // Get the menubar clear of the (modal) auto-opened Datasets window.
    await closeDatasets(page);

    // Options -> Set model version ... -> 6.5.2
    await openVersionMenu(page);
    await expect(page.locator(versionEntry(TARGET))).toBeVisible();
    await page.click(versionEntry(TARGET));

    // Downgrade confirmation (6.5.2 is older than 7.0.0).
    await expect(page.locator(qi('Confirm'))).toBeVisible();
    await page.click(qi('Confirm/OkButton'));
    await expect(page.locator(qi('Confirm'))).toBeHidden();

    // set_version + window.location.reload(). After the reload the app
    // re-fetches get_cfg, which cold-loads 6.5.2 and reports it as active.
    // resume_session re-authenticates from the persisted cookie, so the
    // Datasets window reappears once the new model is ready.
    await page.waitForLoadState('load');
    await expect(page.locator(qi('Datasets'))).toBeVisible();

    // The selection survived the reload: it can only have come from the
    // server-side session, since nothing client-side carried it over.
    await expect.poll(() => activeVersion(page)).toBe(TARGET);
    // ...and the title now carries the switched-to version.
    expect(await activeTitleEn(page)).toContain(TARGET);

    // Clear the (modal) Datasets window again so its blocker stops
    // intercepting menubar clicks.
    await closeDatasets(page);

    // UI confirmation: the version submenu now marks 6.5.2 as the active
    // (disabled) entry and offers 7.0.0 as switchable.
    await openVersionMenu(page);
    const enabledOf = v =>
        page.evaluate(
            ver => qx.core.Id.getQxObject(`Menu/Options/Versions/${ver}`).getEnabled(),
            v
        );
    expect(await enabledOf(TARGET)).toBe(false);
    expect(await enabledOf(ACTIVE)).toBe(true);
});
