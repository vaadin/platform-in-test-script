const { expect } = require('@playwright/test');
const { log, args, createPage, closePage, takeScreenshot, waitForServerReady } = require('./test-utils');

// Smoke test for the bakery (Spring and Quarkus) built as a GraalVM native image.
// On the JVM the bakery is tested by its own TestBench ITs, which a native build skips.
// Things like missing reflection metadata only break in native, and they usually break
// the first navigation, so each view has to render its grid with rows.
// See https://github.com/vaadin/flow/issues/28021

(async () => {
    const arg = args();
    const page = await createPage(arg.headless, arg.ignoreHTTPSErrors);
    const url = (path) => new URL(path, arg.url).toString();
    const shot = (name) => takeScreenshot(page, arg, __filename, name);
    const serverError = page.locator('text=/Internal Server Error|exception while trying to navigate/i');

    // Opens a view and checks it renders a grid with rows and no server error
    const checkView = async (path, tag) => {
        log(`Testing ${path || 'storefront'} view`);
        if (path !== undefined) {
            await page.goto(url(path));
        }
        const view = page.locator(tag).first();
        await expect(view, `${tag} rendered`).toBeVisible({ timeout: 30000 });
        await expect.poll(() => view.locator('vaadin-grid-cell-content').count(), {
            message: `rows in the grid of ${tag}`, timeout: 30000,
        }).toBeGreaterThan(0);
        await expect(serverError, 'no server error on the page').toHaveCount(0);
        await shot(tag);
    };

    // The vaadin-login-overlay host has no box, so it is never visible: wait for its username field
    await waitForServerReady(page, url('login'), arg, { selector: 'input[name="username"]' });
    await shot('login');

    log('Testing login');
    await page.getByLabel('Email').fill('admin@vaadin.com');
    await page.getByLabel('Password').first().fill('admin');
    await page.getByRole('button', { name: 'Sign in' }).click();

    // Login lands on the storefront
    await checkView(undefined, 'storefront-view');
    await checkView('dashboard', 'dashboard-view');
    await checkView('users', 'vaadin-crud');
    await checkView('products', 'vaadin-crud');

    await closePage(page, arg);
})();
