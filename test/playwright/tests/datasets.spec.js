const { login, closeDatasets, qi, qI, qtr, test, expect } = require('./agrammonTesting');

test('Datasets', async ({ page }) => {
    // login; datasets table is opened automatically
    await login(page);
    await closeDatasets(page);

    // create new dataset 
    await page.click(qi('Menu/FileButton'));
    await expect(page.locator(qi('Menu/File'))).toBeVisible();
    await page.click(qi('Menu/File/NewDatasetButton'));
    await expect(page.locator(qi('Menu/File'))).toBeHidden();
    await expect(page.locator(qi('DatasetCreate'))).toBeVisible();
    //    await page.fill(qI('DatasetCreate/DatasetName'), 'AGTesting');
    await page.fill(qi('DatasetCreate/DatasetName'), 'AGTesting');
    await page.click(qi('DatasetCreate/CreateButton'));
    await expect(page.locator(qi('Datasets'))).toBeHidden();

    // delete dataset
    await page.click(qi('Menu/FileButton'));
    await page.click(qi('Menu/File/ManageDatasetsButton'));
    await expect(page.locator(qi('Datasets'))).toBeVisible();
    await expect(page.locator(qi('Datasets/DatasetTable'))).toBeVisible();
    // TODO: select row/col explicitely
    await expect(page.locator(':nth-match([data-qx-table-cell-row="0"], 1)')).toContainText('AGTesting');
    await page.click(qtr(0));

    // cancel deletion
    await page.click(qi('Datasets/DatasetTable/DeleteButton'));
    await expect(page.locator(qi('Confirm'))).toBeVisible();
    await page.click(qi('Confirm/CancelButton'));
    await expect(page.locator(qi('Confirm'))).toBeHidden();

    // confirm deletion
    await page.click(qi('Datasets/DatasetTable/DeleteButton'));
    await expect(page.locator(qi('Confirm'))).toBeVisible();
    await page.click(qi('Confirm/OkButton'));
    await expect(page.locator(qi('Confirm'))).toBeHidden();
    // info popup
    await expect(page.locator(qi('Error'))).toBeVisible();
    await page.click(qi('Error/OkButton'));
    await expect(page.locator(qi('Error'))).toBeHidden();

    await page.click(qi('Datasets/CloseButton'));
    await expect(page.locator(qi('Datasets'))).toBeHidden();
});
