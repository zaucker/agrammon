// @ts-check
const { defineConfig, devices } = require('@playwright/test');

// The instance under test. runSingle7.sh serves the multi-version single-farm
// model on port 20002 (frontend/compiled/source via SOURCE_MODE=1). Override
// with AGRAMMON_URL when pointing at another deployment.
const baseURL = process.env.AGRAMMON_URL || 'http://localhost:20002';

module.exports = defineConfig({
    testDir: './tests',
    // Cold in-process model loads (first switch to a not-yet-resident version)
    // can take 30-60s, plus the page reload afterwards. Be generous.
    timeout: 180 * 1000,
    expect: { timeout: 90 * 1000 },
    // Qooxdoo single-page app with shared server-side session state; run serially.
    fullyParallel: false,
    workers: 1,
    forbidOnly: !!process.env.CI,
    retries: 0,
    reporter: [['list']],
    use: {
        baseURL,
        headless: true,
        viewport: { width: 1280, height: 1200 },
        ignoreHTTPSErrors: true,
        actionTimeout: 30 * 1000,
        navigationTimeout: 60 * 1000,
        trace: 'retain-on-failure',
        screenshot: 'only-on-failure',
        video: 'retain-on-failure',
    },
    projects: [
        {
            name: 'chromium',
            use: { ...devices['Desktop Chrome'] },
        },
    ],
});
