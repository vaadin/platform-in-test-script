const fs = require('fs');
const { expect } = require('@playwright/test');
const { log, warn, args, createPage, closePage, takeScreenshot, waitForServerReady, dismissDevmode } = require('./test-utils');

// Bakery rewritten on Vaadin 25.4 (branch v25.4 of bakery-app-starter-flow-spring).
// Each step names the 25.3 or 25.4 feature it guards, so a failure points at the platform change that broke it.
// The H2 dataset is reloaded on every boot and its dates are shifted to today, so the test places its own order
// and never asserts on absolute dates.

(async () => {
    const arg = args();
    const page = await createPage(arg.headless, arg.ignoreHTTPSErrors);
    const url = (path) => new URL(path, arg.url).toString();
    const shot = (name, p = page) => takeScreenshot(p, arg, __filename, name);
    // Unique per run, so the staff can tell this order apart from any other
    const run = Date.now();
    const email = `pit-${run}@bakery.test`;
    const lastName = `Tester${run}`;
    const notification = (p, text) => p.locator('vaadin-notification-card').filter({ hasText: text }).first();
    // Every Content Security Policy violation the browser reports, enforced or report-only, in every context
    const cspViolations = [];
    const watchCsp = async (context, who) => {
        await context.exposeBinding('__pitCsp', (source, v) => cspViolations.push({ who, path: new URL(source.page.url()).pathname, ...v }));
        await context.addInitScript(() => document.addEventListener('securitypolicyviolation', e => window.__pitCsp({
            disposition: e.disposition, directive: e.effectiveDirective, blocked: e.blockedURI, source: `${e.sourceFile}:${e.lineNumber}`,
        }), true));
    };
    await watchCsp(page.context(), 'guest');

    await waitForServerReady(page, url('shop'), arg, { selector: '.product-card' });
    await dismissDevmode(page);

    // --- Content Security Policy (25.4): the bootstrap page carries a nonce based policy ---
    log('Testing Content Security Policy header');
    const bootstrap = await page.request.get(url('shop'));
    const policy = bootstrap.headers()['content-security-policy'] || bootstrap.headers()['content-security-policy-report-only'];
    expect(policy, 'Content-Security-Policy or its Report-Only variant').toMatch(/script-src 'nonce-[^']+' 'strict-dynamic'/);

    // --- Storefront: signals bindChildren, URL mirrored filters, InputMode.SEARCH ---
    log('Testing storefront filters');
    const cards = page.locator('.product-card');
    const allCards = await cards.count();
    expect(allCards).toBeGreaterThan(3);
    const search = page.locator('vaadin-text-field').filter({ has: page.locator('input[inputmode="search"]') }).first();
    await search.locator('input').fill('sourdough');
    await expect.poll(() => cards.count()).toBeLessThan(allCards);
    await expect(page).toHaveURL(/[?&]q=sourdough/);
    await shot('shop-search');
    await search.locator('input').fill('');
    await expect.poll(() => cards.count()).toBe(allCards);

    // --- MultiSelectComboBox select all button and its i18n (25.4) ---
    log('Testing allergen filter select all');
    const without = page.locator('vaadin-multi-select-combo-box').first();
    await without.locator('[part~="toggle-button"]').click();
    const selectAll = page.locator('vaadin-multi-select-combo-box-select-all-button');
    await expect(selectAll).toBeVisible();
    await expect.poll(() => selectAll.evaluate(e => e.shadowRoot.textContent.trim())).toBe('Select all');
    await selectAll.click();
    // Products with no allergen at all, like the drinks, stay in the list
    await expect.poll(() => selectAll.evaluate(e => e.shadowRoot.textContent.trim())).toBe('Deselect all');
    await page.keyboard.press('Escape');
    await expect.poll(() => cards.count()).toBeLessThan(allCards);
    await expect(page).toHaveURL(/[?&]without=/);
    await shot('shop-without-all');
    await without.locator('[part~="toggle-button"]').click();
    await selectAll.click();
    await page.keyboard.press('Escape');
    await expect.poll(() => cards.count()).toBe(allCards);

    // --- Product page: @DynamicPageTitle, Markdown, nested menu (25.4 @Menu parent) ---
    log('Testing product page');
    await page.goto(url('shop/product/sourdough-loaf'));
    await expect(page.locator('.product-view')).toBeVisible();
    await expect(page).toHaveTitle(/Sourdough loaf/);
    await expect(page.locator('.product-view vaadin-markdown')).toContainText('Baked this morning');
    await expect(page.locator('vaadin-side-nav-item[path="shop"] > vaadin-side-nav-item[path="hours"]')).toHaveCount(1);
    await shot('product');

    // --- Cart badge bound to a signal, Badge component ---
    log('Testing cart');
    await page.locator('.product-view').getByRole('button', { name: 'Add', exact: true }).click();
    await expect(notification(page, 'added')).toBeVisible();
    await page.goto(url('shop'));
    await page.getByRole('button', { name: 'Add Baguette to the cart' }).click();
    await expect(page.locator('a.cart-badge vaadin-badge')).toHaveText('2');
    await page.goto(url('cart'));
    await expect(page.getByText('Total', { exact: false }).first()).toBeVisible();
    await shot('cart');

    // --- Checkout: Breadcrumbs router mode, validation groups, InputMode.TEL ---
    log('Testing checkout contact');
    await page.getByRole('button', { name: 'Checkout' }).click();
    await expect(page).toHaveURL(/checkout\/contact/);
    await expect(page.locator('vaadin-breadcrumbs')).toBeVisible();
    await page.getByRole('button', { name: 'Continue' }).click();
    await expect(page.locator('vaadin-text-field[invalid]').first()).toBeVisible();
    await page.getByLabel('First name').fill('Pit');
    await page.getByLabel('Last name').fill(lastName);
    await page.getByLabel('Email').fill(email);
    await expect(page.locator('input[inputmode="tel"]')).toHaveCount(1);
    await page.getByLabel('Phone').fill('+34 600 000 000');
    await shot('checkout-contact');
    await page.getByRole('button', { name: 'Continue' }).click();

    // --- Pickup slot: DatePicker disabled dates and DateMetadataProvider (25.3) ---
    log('Testing pickup slot');
    await expect(page).toHaveURL(/checkout\/slot/);
    const day = page.locator('.slot-picker vaadin-date-picker');
    await day.locator('[part~="toggle-button"]').click();
    await expect.poll(() => page.locator('vaadin-month-calendar [part~="date"][disabled]').count()).toBeGreaterThan(0);
    await shot('checkout-calendar');
    await page.locator('vaadin-month-calendar [part~="date"]:not([disabled])').first().click();
    const time = page.locator('.slot-picker vaadin-select').last();
    if (!(await time.evaluate(s => s.value))) {
        await time.click();
        await page.locator('vaadin-select-item:visible').first().click();
    }
    const next = page.getByRole('button', { name: 'Continue' });
    await expect(next).toBeEnabled();
    await next.click();

    // --- Review: Button disable on click until response (25.4) ---
    log('Testing place order with a double click');
    await expect(page).toHaveURL(/checkout\/review/);
    await page.getByRole('button', { name: 'Place the order' }).dblclick();
    await expect(page).toHaveURL(/checkout\/done/);
    const tracking = await page.getByLabel('Your tracking link').inputValue();
    const reference = tracking.match(/ORD-\d{4}-\d+/)[0];
    log(`Placed ${reference}`);
    await shot('checkout-done');

    // --- Clipboard.onClick().writeText (25.3) ---
    log('Testing copy the tracking link');
    await page.context().grantPermissions(['clipboard-read', 'clipboard-write'], { origin: new URL(arg.url).origin });
    await page.getByRole('button', { name: 'Copy the link' }).click();
    await expect(notification(page, 'Link copied')).toBeVisible();
    expect(await page.evaluate(() => navigator.clipboard.readText())).toBe(tracking);

    // The guest keeps following the order while the staff work on it
    await page.goto(tracking);
    await expect(page.getByRole('heading', { name: `Order ${reference}` })).toBeVisible();
    await shot('tracking');

    // --- Role landing by VaadinSecurityConfigurer.successUrlResolver (25.4) ---
    log('Testing role landing');
    const barista = await staff('barista@bakery.test', 'barista', /\/orders$/);
    const baker = await staff('baker@bakery.test', 'baker', /\/kitchen$/);
    const admin = await staff('admin@bakery.test', 'admin', /\/admin\/dashboard$/);
    // A deep link interrupted by the login comes back after it
    const late = await staff('barista@bakery.test', 'barista', new RegExp(`/orders/${reference}(\\?continue)?$`), `orders/${reference}`);
    await late.context().close();

    // --- Dashboard component and Charts ---
    log('Testing dashboard');
    await expect.poll(() => admin.locator('vaadin-dashboard-widget').count()).toBeGreaterThanOrEqual(4);
    await expect.poll(() => admin.locator('vaadin-chart').count()).toBeGreaterThanOrEqual(3);
    await shot('dashboard', admin);

    // --- Order board: GridI18n, details decoupled from selection, select all (25.3) ---
    log('Testing order board');
    const board = barista.locator('vaadin-grid').first();
    // Only one order for this customer, even though Place the order was double clicked
    await barista.locator('input[placeholder="Reference, name, phone or email"]').fill(email);
    await expect(board.locator('vaadin-grid-cell-content:visible').filter({ hasText: reference })).toBeVisible();
    await expect.poll(() => board.evaluate(g => g.size)).toBe(1);
    await expect(board.locator('[aria-label="Select all orders"]')).toHaveCount(1);
    await expect(board.locator('[aria-label="Select this order"]:visible')).toHaveCount(1);
    await board.locator('vaadin-grid-cell-content:visible').filter({ hasText: reference }).click();
    await expect(barista.locator('.order-board__band')).toBeVisible();
    await expect(barista.getByRole('button', { name: 'Confirm selected' })).toBeDisabled();
    await shot('board-details', barista);

    // --- GridContextMenu dynamic content provider (25.4): column chooser on the header ---
    log('Testing column chooser');
    const sorter = (name) => board.locator('vaadin-grid-sorter').filter({ hasText: name });
    await expect(sorter('Customer')).toHaveAttribute('aria-label', 'Sort by this column');
    await sorter('Customer').click({ button: 'right' });
    // The provider is told which column was clicked, and lists that one first
    const columns = barista.locator('vaadin-context-menu-item vaadin-checkbox');
    await expect(columns.first()).toHaveText('Customer');
    await expect(columns.filter({ hasText: 'Total' })).not.toHaveAttribute('checked');
    await columns.filter({ hasText: 'Total' }).click();
    await barista.keyboard.press('Escape');
    await expect(sorter('Total')).toBeVisible();
    await shot('board-columns', barista);

    // --- Shared signals: the kitchen and the guest see the staff's changes live (25.3) ---
    log('Testing live kitchen board');
    const ticket = (p) => p.locator('.kitchen-board__ticket').filter({ hasText: reference });
    const column = (p, n) => p.locator('.kitchen-board__column').nth(n);
    await expect(ticket(baker)).toHaveCount(0);
    await board.locator('[aria-label="Select this order"]:visible').check();
    await barista.getByRole('button', { name: 'Confirm selected' }).click();
    await expect(notification(barista, 'order(s) updated')).toBeVisible();
    await expect(column(baker, 0).locator('.kitchen-board__ticket').filter({ hasText: reference })).toBeVisible();
    await expect(page.getByText('Order confirmed')).toBeVisible();
    await ticket(baker).getByRole('button', { name: 'Start baking' }).click();
    await expect(column(baker, 1).locator('.kitchen-board__ticket').filter({ hasText: reference })).toBeVisible();
    await expect(page.getByText('In the oven')).toBeVisible();
    await shot('kitchen', baker);
    await shot('tracking-live');

    // --- MessageList bubble variant, the staff message reaches the guest live ---
    log('Testing conversation');
    await barista.goto(url(`orders/${reference}`));
    const input = barista.locator('.order-detail vaadin-message-input textarea');
    await input.fill('Your bread is in the oven');
    await barista.locator('.order-detail vaadin-message-input').getByRole('button', { name: 'Send' }).click();
    await expect(page.locator('vaadin-message-list[theme~="bubble"]')).toContainText('Your bread is in the oven');
    await shot('conversation');

    await ticket(baker).getByRole('button', { name: 'Mark ready' }).click();
    await expect(column(baker, 2).locator('.kitchen-board__ticket').filter({ hasText: reference })).toBeVisible();

    // --- Hand over from the kitchen issues the invoice ---
    log('Testing hand over and invoice');
    await admin.goto(url('kitchen'));
    await ticket(admin).getByRole('button', { name: 'Mark picked up' }).click();
    await expect(ticket(admin)).toHaveCount(0);
    await expect(page.locator('.tracking-view__header')).toContainText('Picked up');

    // --- Download.onClick (25.4), PDF Viewer (25.4 preview), Badge ---
    await admin.goto(url('admin/invoices'));
    const invoices = admin.locator('vaadin-grid').first();
    await admin.locator('input[placeholder="Number or customer"]').fill(lastName);
    await expect.poll(() => invoices.evaluate(g => g.size)).toBe(1);
    await expect(invoices.locator('vaadin-badge:visible').filter({ hasText: 'Issued' })).toBeVisible();
    const [download] = await Promise.all([
        admin.waitForEvent('download'),
        admin.getByRole('button', { name: 'Export as CSV' }).click(),
    ]);
    expect(download.suggestedFilename()).toBe('invoices.csv');
    const csv = fs.readFileSync(await download.path(), 'utf8');
    expect(csv.split('\n')[0].trim()).toBe('number,issued,customer,net,vat,gross,status');
    expect(csv).toContain(lastName);
    await invoices.locator('vaadin-button[aria-label="View the invoice"]:visible').click();
    const pdf = admin.locator('vaadin-dialog[opened] vaadin-pdf-viewer');
    await expect(pdf).toBeVisible();
    await shot('invoice-pdf', admin);
    // Scoped to the dialog: in dev mode a dev tools notification has a Close button too
    await admin.locator('vaadin-dialog[opened]').getByRole('button', { name: 'Close', exact: true }).click();

    // --- Grid Pro, Switch, ComboBox partial match, Markdown, modular Upload (25.3) ---
    log('Testing product admin');
    await admin.goto(url('admin/products'));
    await expect(admin.locator('vaadin-grid-pro')).toBeVisible();
    const onSale = admin.locator('vaadin-grid-pro vaadin-switch:visible').first();
    // Flipped and flipped back: the second change goes in on the row the first one saved
    const checked = () => onSale.evaluate(s => s.checked);
    const wasOnSale = await checked();
    await onSale.click();
    await expect(notification(admin, 'Saved')).toBeVisible();
    await expect.poll(checked).toBe(!wasOnSale);
    await onSale.click();
    await expect.poll(checked).toBe(wasOnSale);
    await admin.reload();
    await expect.poll(checked).toBe(wasOnSale);
    // In dev mode the Copilot layer can intercept the pointer over the grid actions, see k8s-demo.js
    await admin.locator('vaadin-grid-pro vaadin-button[aria-label="Edit"]:visible').first().dispatchEvent('click');
    const editor = admin.locator('vaadin-dialog[opened][aria-label="Product"]');
    await expect(editor.getByLabel('Description in markdown')).toBeVisible();
    const category = editor.locator('vaadin-combo-box').first();
    await category.locator('input').fill('ake');
    await expect(admin.locator('vaadin-combo-box-item').filter({ hasText: 'Cakes' })).toBeVisible();
    await admin.keyboard.press('Escape');
    await editor.getByLabel('Description in markdown').fill('# Pit loaf\n\nBaked by **PiT**');
    await expect(editor.locator('vaadin-markdown').filter({ hasText: 'Baked by PiT' })).toBeVisible();
    const [chooser] = await Promise.all([
        admin.waitForEvent('filechooser'),
        editor.locator('vaadin-upload-button').dispatchEvent('click'),
    ]);
    await chooser.setFiles({ name: 'pit.png', mimeType: 'image/png', buffer: PNG });
    const file = editor.locator('vaadin-upload-file-list vaadin-upload-file').filter({ hasText: 'pit.png' });
    await expect(file).toHaveAttribute('complete', '');
    await expect(file).not.toHaveAttribute('error', /.*/);
    await shot('product-editor', admin);
    await admin.keyboard.press('Escape');

    // --- Navigation and request events of the service event bus (25.4), UI.triggerAfter (25.3) ---
    log('Testing diagnostics');
    await admin.goto(url('admin/diagnostics'));
    await admin.getByRole('button', { name: 'Reset the counters' }).click();
    await admin.goto(url('orders'));
    await admin.goto(url('admin/diagnostics'));
    await admin.getByRole('button', { name: 'Refresh' }).click();
    const navigations = admin.locator('table').filter({ hasText: 'Completed' }).first();
    await expect(navigations).toContainText('orders');
    await admin.getByRole('button', { name: 'Schedule a deferred callback' }).click();
    await expect(notification(admin, 'Delivered after')).toBeVisible({ timeout: 15000 });
    await shot('diagnostics', admin);

    // --- AI form controller: the assistant panel, or why it is off when there is no OPENAI_API_KEY ---
    // Asking the model costs money and its answers vary, so the panel is checked and never used
    log('Testing counter order assistant');
    await openView(barista, 'orders/new', 'Counter order');
    await expect(barista.getByLabel('Known customer')).toBeVisible();
    // The server decides from its own environment, so the page says which case this is
    const assistantOff = barista.locator('.assistant-off');
    const whatTheySaid = barista.getByLabel('What the customer said');
    await expect(assistantOff.or(whatTheySaid)).toBeVisible();
    if (await assistantOff.isVisible()) {
        await expect(assistantOff).toContainText('Assistant off');
    } else {
        await expect(barista.getByRole('button', { name: 'Fill the form' })).toBeVisible();
    }
    await shot('counter-order', barista);

    // --- Aura and Lumo switched at runtime, dark color scheme, language in place ---
    log('Testing theme and language');
    // In dev mode the Copilot layer can intercept the pointer over the header too, as over the grid actions
    await admin.locator('vaadin-menu-bar-button:has(vaadin-menu-bar-item[aria-label="Theme"])').dispatchEvent('click');
    await admin.locator('vaadin-menu-bar-item').filter({ hasText: 'Default (Aura)' }).dispatchEvent('click');
    await expect.poll(() => admin.evaluate(() => [...document.querySelectorAll('link[rel=stylesheet]')]
        .some(l => /aura/i.test(l.href)))).toBe(true);
    // The choice is stored on the user, so toggle from whatever the last session left
    const scheme = () => admin.evaluate(() => getComputedStyle(document.documentElement).colorScheme);
    const wasDark = /dark/.test(await scheme());
    await admin.getByRole('button', { name: 'Toggle dark mode' }).dispatchEvent('click');
    await expect.poll(async () => /dark/.test(await scheme())).toBe(!wasDark);
    await shot('aura-dark', admin);
    await admin.locator('vaadin-menu-bar-button:has(vaadin-menu-bar-item[aria-label="Language"])').dispatchEvent('click');
    await admin.locator('vaadin-menu-bar-item').filter({ hasText: 'Español' }).dispatchEvent('click');
    await expect(admin.locator('vaadin-side-nav-item').filter({ hasText: 'Pedidos' }).first()).toBeVisible();
    await shot('spanish', admin);

    // --- Content Security Policy (25.4): nothing in the walk is refused, or would be under the strict mode ---
    log('Testing Content Security Policy violations');
    // web-speech 3.0.0 sends its JavaScript as strings on the counter order, parttio/web-speech#5
    const known = v => v.directive === 'script-src' && v.blocked === 'eval' && v.path.endsWith('/orders/new');
    cspViolations.filter(known).forEach(v => warn('> Known CSP violation:', JSON.stringify(v), '\n'));
    expect(cspViolations.filter(v => !known(v)), 'Content Security Policy violations').toEqual([]);

    for (const p of [barista, baker, admin]) {
        await p.context().close();
    }
    log('All bakery-v25.4 tests passed');
    await closePage(page, arg);

    // Signs in a staff member in a context of their own, so each role keeps its session
    async function staff(email, password, landing, path = 'login') {
        const context = await page.browser.newContext({ locale: 'en-US', viewport: { width: 1792, height: 970 } });
        await watchCsp(context, email);
        const p = await context.newPage();
        p.on('pageerror', e => warn('> JSERROR:', ('' + e).replace(/\s+/g, ' '), '\n'));
        await p.goto(url(path));
        await p.locator('input[name="username"]').fill(email);
        await p.locator('input[name="password"]').fill(password);
        await p.locator('vaadin-button').filter({ hasText: 'Log in' }).first().click();
        await expect(p).toHaveURL(landing);
        await dismissDevmode(p);
        return p;
    }

    async function openView(p, path, title) {
        await p.locator(`vaadin-side-nav-item[path="${path}"]`).click();
        await expect(p.locator('span.view-title')).toHaveText(title);
    }
})();

// A 1x1 transparent PNG for the photo upload
const PNG = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=', 'base64');
