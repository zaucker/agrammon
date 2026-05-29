const { test, expect } = require('@playwright/test');
const { qi, qI, qtr } = require('./qx');

exports.test   = test;
exports.expect = expect;
exports.qi     = qi;
exports.qI     = qI;
exports.qtr    = qtr;

// selector for table cell in a specific table; the data-qx-object-id is a custom addition in Agrammon
// whereas data-qx-table-cell-row and -col are standard Qooxdoo attributes
//qtc = (table, row, col) => `[data-qx-object-id="${table}"][data-qx-table-cell-row="${row}"][data-qx-table-cell-col="${col}"]`;

const qtc = (table, row, col) => `[data-qx-object-id="${table}"] [data-qx-table-cell-row="${row}"][data-qx-table-cell-col="${col}"]`;

exports.qstc = async (page, table, row, col, value) => {
    await page.click(qtc(table, row, col));
    await page.keyboard.type(String(value));
};

exports.qstsi = async (page, table, row, col, itemNumber) => {
    await page.click(qtc(table, row, col));
    for (let i=0; i<itemNumber; i++) {
        await page.keyboard.press('ArrowDown');
    }
    await page.keyboard.press('Space');
};


exports.qstsm = async (page, table, row, col, value) => {
    await page.click(qtc(table, row, col));
    await page.locator(`text="${value}"`).last().click();
};


exports.qstsl = async (page, table, row, col, value) => {
    await page.click(qtc(table, row, col));
    let locator = page.locator(qtc(table, row, col));
    let labels = await locator.allInnerTexts();
    console.log('labels=', labels);
    let lastText = '';
    let text = await locator.innerText();
    // go to first entry
    while (lastText != text) {
        await page.keyboard.press('ArrowUp');
        lastText = text;
        text = await locator.innerText();
        console.log('text=', text);
    }

    lastText = '';
    let found = false;
    console.log('searching for', value);
    console.log('text=', text, ', lastText=', lastText);
    while (!found && text != lastText) {
        lastText = text;
        found = (text === value);
        if (found) {
            await page.keyboard.press('Space');
        }
        else {
            await page.keyboard.press('ArrowDown');
        }
        text = await locator.innerText();
        console.log('text=', text, ', lastText=', lastText, ', found=', found);
    }
};


exports.qtc = qtc;

// Credentials default to the seeded local dev/test user
// (test@agrammon.ch / agrammon, set via AGRAMMON_DEV_PASSWORD at DB init).
// Override with AGRAMMON_USER / AGRAMMON_PASSWORD.
const AGRAMMON_USER     = process.env.AGRAMMON_USER     || 'test@agrammon.ch';
const AGRAMMON_PASSWORD = process.env.AGRAMMON_PASSWORD || 'agrammon';
exports.AGRAMMON_USER     = AGRAMMON_USER;
exports.AGRAMMON_PASSWORD = AGRAMMON_PASSWORD;

// Navigate to the app (baseURL from playwright.config.js) and wait for the
// login dialog to appear.
const startAgrammon = async (page) => {
    await page.goto('/');
    await expect(page).toHaveTitle(/Agrammon/);
    await expect(page.locator(qi('Login'))).toBeVisible();
};
exports.startAgrammon = startAgrammon;

// Full login flow: open the app, authenticate, and wait until the
// auto-opened Datasets window is visible (the post-login steady state).
exports.login = async (page, user = AGRAMMON_USER, password = AGRAMMON_PASSWORD) => {
    await startAgrammon(page);
    await page.fill(qI('Login/Username'), user);
    await page.fill(qI('Login/Password'), password);
    await page.click(qi('Login/LoginButton'));
    await expect(page.locator(qi('Datasets'))).toBeVisible();
};

// Close the auto-opened Datasets window. Right after login a DatasetCache
// refresh fires `datasetsLoading`, which calls setEnabled(false) on the
// window. Qooxdoo disables widgets via a CSS class, not the native disabled
// attribute, so Playwright happily "clicks" the Close button while qooxdoo
// silently ignores the event. Retry until the window is actually hidden.
exports.closeDatasets = async (page) => {
    await expect(async () => {
        await page.click(qi('Datasets/CloseButton'));
        await expect(page.locator(qi('Datasets'))).toBeHidden({ timeout: 3000 });
    }).toPass({ timeout: 30 * 1000 });
};
