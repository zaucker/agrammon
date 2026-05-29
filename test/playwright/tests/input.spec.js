const { login, AGRAMMON_USER, qi, qI, qtr, qtc, qstc, qstsi, qstsm, qstsl, test, expect } = require('./agrammonTesting');

test.use({ viewport: { width: 1600, height: 1200 } });

test('Input', async ({ page }) => {
    // login; datasets table is opened automatically
    await login(page);
    await expect(page.locator(qi('Info/User'))).toContainText(AGRAMMON_USER);

    await expect(page.locator(qi('Datasets'))).toBeVisible();
    await expect(page.locator(qi('Datasets/DatasetTable'))).toBeVisible();
    await expect(page.locator(qtc('Datasets/DatasetTable', 0, 0))).toContainText('AGTest');
    await page.click(qtc('Datasets/DatasetTable', 0, 0));
    await page.click(qi('Datasets/OpenButton'));
    await expect(page.locator(qi('Info/Dataset'))).toContainText('AGTest');

    await page.click(qi('NavBar/Livestock::DairyCow[]'));
    await page.click(qi('NavBar/Livestock::DairyCow[MK]'));
    await expect(page.locator(qtc('Input/PropEditor', 0, 4))).toContainText('Animal category');
    await expect(page.locator(qtc('Input/PropEditor', 0, 5))).toContainText('Dairy cows');

    // text input
    await expect(page.locator(qtc('Input/PropEditor', 1, 4))).toContainText('Number of animals');
    await qstc(page, 'Input/PropEditor', 1, 5, 42);
    await expect(page.locator(qtc('Input/PropEditor', 2, 4))).toContainText('Number of available animal places');
    await qstc(page, 'Input/PropEditor', 2, 5, 43);


    // select box by model
    await expect(page.locator(qtc('Input/PropEditor', 16, 4))).toContainText('Housing system');
    await qstsm(page, 'Input/PropEditor', 16, 5, 'tied housing slurry');

    // select box by index
    await expect(page.locator(qtc('Input/PropEditor', 17, 4))).toContainText('Mitigation options for loose housing systems');
    await qstsi(page, 'Input/PropEditor', 17, 5, 2);

    await page.pause();
    await qstsl(page, 'Input/PropEditor', 16, 5, 'loose housing slurry');

    await page.click(qi('Input'));

});
