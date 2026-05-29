const { startAgrammon, qi, qI, test, expect } = require('./agrammonTesting');

test('Login Help', async ({ page }) => {
    startAgrammon(page);

    await page.click('[data-qx-object-id="Login/HelpButton"]');
    await expect(page.locator('[data-qx-object-id="Login/HelpWindow"]')).toBeVisible();
    await page.click('[data-qx-object-id="Login/HelpWindow/CloseButton"]');
    await expect(page.locator('[data-qx-object-id="Login/HelpWindow"]')).toBeHidden();
});
