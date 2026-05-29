const { login, closeDatasets, qi, qI, test, expect } = require('./agrammonTesting');

test('Login/Logout app', async ({ page }) => {
    // login; datasets table is opened automatically
    await login(page);
    await closeDatasets(page);

    // logout; 
    await page.click(qi('Menu/FileButton'));
    await expect(page.locator(qi('Menu/File'))).toBeVisible();
    await page.click(qi('Menu/File/LogoutButton'));
    await expect(page.locator(qi('Menu/File'))).toBeHidden();
    await expect(page.locator(qi('Login'))).toBeVisible();

});
