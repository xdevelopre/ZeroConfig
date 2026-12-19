import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import { chromium } from 'playwright';

const base = process.env.SITE_URL || 'http://127.0.0.1:4173/';
const adminHtml = fs.readFileSync('admin.html', 'utf8');
const indexHtml = fs.readFileSync('index.html', 'utf8');
const cssText = fs.readFileSync('storefront-reference.css', 'utf8');

for (const [file, html] of [['index.html', indexHtml], ['admin.html', adminHtml]]) {
  const scripts = [...html.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script>/gi)].map(match => match[1]);
  assert.ok(scripts.length, file + ' must contain an inline application script');
  for (const source of scripts) {
    const wrapped = '(async()=>{\n' + source + '\n})()';
    new vm.Script(wrapped, { filename: file });
  }
}
assert.match(indexHtml, /storefront-reference\.css\?v=15/);
assert.match(indexHtml, /current:\['pending_review','accepted','awaiting_payment'\]/);
assert.match(indexHtml, /rejected:\['rejected'\]/);
assert.match(adminHtml, /pending_review','awaiting_payment/);
assert.ok(!/aspect-ratio:16\/6|۱۶:۶|۱۶۰۰×۶۰۰/.test(adminHtml), 'Admin ad preview and guidance must no longer use 16:6');
assert.ok(!/aspect-ratio:16\/6/.test(cssText), 'Storefront ad CSS must no longer use 16:6');
assert.ok((cssText.match(/aspect-ratio:16\/9/g) || []).length >= 5, 'All homepage ad frame rules must use 16:9');

const categoryTemplateStart = indexHtml.indexOf('<template id="page-categories">');
const categoryTemplateEnd = indexHtml.indexOf('</template>', categoryTemplateStart);
const homeTemplateStart = indexHtml.indexOf('<template id="page-index">');
const homeTemplateEnd = indexHtml.indexOf('</template>', homeTemplateStart);
assert.ok(categoryTemplateStart >= 0 && categoryTemplateEnd > categoryTemplateStart, 'Category page template must exist');
assert.ok(homeTemplateStart >= 0 && homeTemplateEnd > homeTemplateStart, 'Home page template must exist');
const categoryTemplate = indexHtml.slice(categoryTemplateStart, categoryTemplateEnd);
const homeTemplate = indexHtml.slice(homeTemplateStart, homeTemplateEnd);
assert.match(categoryTemplate, /id="categoryList"/, 'The categories page must provide a circular category list');
assert.doesNotMatch(homeTemplate, /digikala-category-reference|dz-category-tile-image|categoryArtMarkup/, 'Category artwork must never be rendered on the homepage');
assert.doesNotMatch(indexHtml, /id="zcWelcome"|page-welcome/, 'The welcome screen must remain removed');
assert.match(indexHtml, /data-nav="messages"/, 'Mobile navigation must include the conversations route');
assert.ok(indexHtml.includes('<small>گفتگوها</small>'), 'The bottom navigation label must read گفتگوها');
assert.ok(indexHtml.includes('.mobile-nav{display:grid;grid-template-columns:repeat(5,minmax(0,1fr))'), 'The mobile dock must use five columns');
const sellerStart = indexHtml.indexOf("if(kind==='seller'){");
const sellerEnd = indexHtml.indexOf("if(kind==='notifications')", sellerStart);
assert.ok(sellerStart >= 0 && sellerEnd > sellerStart, 'Seller dashboard logic must exist');
const sellerSource = indexHtml.slice(sellerStart, sellerEnd);
assert.match(sellerSource, /seller_clone_catalog_product/);
assert.match(sellerSource, /seller_submit_store_product/);
assert.match(sellerSource, /p_model:/);
assert.match(sellerSource, /p_condition:/);
assert.match(sellerSource, /p_shipping_info:/);
const existingOfferFields = sellerSource.match(/<div id="sellerExistingFields">([\s\S]*?)<div id="sellerNewFields"/)?.[1] || '';
assert.ok(existingOfferFields, 'Ready catalog offer form must exist');
assert.doesNotMatch(existingOfferFields, /sellerProductStock|sellerProductImages|sellerProductDescription|sellerProductModel/, 'Ready catalog offers must ask only for a product and price');
assert.match(sellerSource, /شناسه کالا:/, 'Seller products must expose their generated SKU');
assert.match(sellerSource, /sellerProductImagePreview/, 'Seller product image links must have a live preview');
assert.match(sellerSource, /sellerTemplateCategory/, 'Ready catalog products must be filtered by category first');
assert.match(sellerSource, /sellerTemplateSearch/, 'Ready catalog products must be searchable by title or SKU');
assert.match(sellerSource, /sellerProductCategoryParent/, 'New product form must offer a main category picker');
assert.match(sellerSource, /sellerProductCategoryChild/, 'New product form must cascade to relevant subcategories');
for (const field of ['sellerFirstName','sellerLastName','sellerPhone','sellerNationalId','sellerEmail','sellerStoreName']) {
  assert.ok(sellerSource.includes('id="' + field + '"'), 'Seller application must include required field: ' + field);
}
assert.match(sellerSource, /p_national_id:nationalId/, 'Seller application must submit the national ID to the database RPC');
assert.ok(adminHtml.includes('r.national_id'), 'Admin seller review must display the applicant national ID');
assert.match(indexHtml, /zc_browse_history_v1/, 'Personalized recommendations must persist local browsing history');
assert.match(indexHtml, /zcRankViewed\(p,'products'\)/, 'Home products must be ranked by actual product views');
assert.match(indexHtml, /zcRecordBrowse\('categories'/, 'Category visits must be recorded for relevant browsing history');
assert.match(homeTemplate, /homeProductRecommendationHint/, 'Home must explain its product recommendation source');
assert.match(indexHtml, /stock_max/, 'Cart quantity must respect the product stock limit');
assert.match(indexHtml, /product_reviews/);
assert.match(indexHtml, /dz-product-highlights/);
assert.match(indexHtml, /source_product_id|seller_clone_catalog_product/);
const checkoutStart = indexHtml.indexOf('<template id="page-checkout">');
const checkoutEnd = indexHtml.indexOf('</template>', checkoutStart);
const checkoutTemplate = indexHtml.slice(checkoutStart, checkoutEnd);
assert.ok(checkoutStart >= 0 && checkoutEnd > checkoutStart, 'Checkout template must exist');
assert.doesNotMatch(checkoutTemplate, /type="email"|name="(?:email|note)"|id="(?:email|note)"|textarea/i, 'Checkout must not request email or a custom note');


const start = adminHtml.indexOf('let adminOrdersLastSeenAt=0;');
const end = adminHtml.indexOf('\n\nfunction activateAdminTab', start);
assert.ok(start >= 0 && end > start, 'Admin notification state helpers must be present');
const readStateCode = adminHtml.slice(start, end);
for (const required of ['getAdminOrdersLocalSeenAt', 'loadAdminOrdersSeenState', 'countUnreadAdminOrders', 'markAdminOrdersRead']) {
  assert.ok(readStateCode.includes(required), 'Missing admin read-state helper: ' + required);
}

const browser = await chromium.launch({ headless: true });
try {
  const page = await browser.newPage({ viewport: { width: 390, height: 844 } });
  await page.goto(new URL('index.html', base).href, { waitUntil: 'domcontentloaded', timeout: 60000 });
  assert.equal(await page.locator('.mobile-nav a').count(), 5, 'The bottom navigation must have five destinations');
  await page.locator('.mobile-nav a[data-nav="messages"]').click();
  await page.waitForURL(/page=account-messages/, { timeout: 15000 });
  await page.locator('#accountSubpageTitle').waitFor({ state: 'visible', timeout: 15000 });
  await page.waitForFunction(() => document.querySelector('#accountSubpageTitle')?.textContent.trim() === 'گفتگوها', null, { timeout: 30000 });
  assert.equal((await page.locator('#accountSubpageTitle').innerText()).trim(), 'گفتگوها', 'Conversations route must open the conversations page');
  await page.locator('.mobile-nav a[data-nav="home"]').click();
  await page.waitForURL(url => !url.searchParams.has('page') || url.searchParams.get('page') === 'index', { timeout: 15000 });
  await page.waitForFunction(() => [...document.styleSheets].some(sheet => (sheet.href || '').includes('storefront-reference.css')), null, { timeout: 20000 });
  const storefrontRatios = await page.evaluate(() => {
    const root = document.createElement('div');
    root.innerHTML = '<a class="home-ad-link"><img class="home-ad-image" alt=""></a><div class="home-ad-rotator"><a class="home-ad-slide"><img class="home-ad-image" alt=""></a></div>';
    document.body.append(root);
    const get = selector => getComputedStyle(root.querySelector(selector)).aspectRatio;
    return {
      link: get('.home-ad-link'),
      image: get('.home-ad-link .home-ad-image'),
      rotator: get('.home-ad-rotator'),
      slideImage: get('.home-ad-slide .home-ad-image')
    };
  });
  for (const [selector, ratio] of Object.entries(storefrontRatios)) {
    assert.equal(ratio.replaceAll(' ', ''), '16/9', 'Storefront ' + selector + ' ratio must be 16:9');
  }


  assert.equal(await page.locator('.category-reference-banner').count(), 0, 'Category artwork banner must not appear on the homepage');
  assert.equal(await page.locator('#homeCategories .dz-category-tile-image').count(), 0, 'Homepage category cards must be text-only');
  assert.equal(await page.locator('.category-ribbon-thumb').count(), 0, 'The horizontal category ribbon must not show category images');
  await page.goto(new URL('index.html?page=categories', base).href, { waitUntil: 'domcontentloaded', timeout: 60000 });
  const categoryRoots = page.locator('#categoryList .category-round-tile');
  await categoryRoots.first().waitFor({ state: 'visible', timeout: 20000 });
  assert.equal(await categoryRoots.count(), 20, 'The category page must show 20 circular main categories');
  await categoryRoots.first().click();
  const subcategories = page.locator('#categoryList .category-round-tile');
  await page.waitForFunction(() => document.querySelectorAll('#categoryList .category-round-tile').length === 10, null, { timeout: 20000 });
  assert.equal(await subcategories.count(), 10, 'Selecting a main category must reveal its 10 circular subcategories');
  const categorySprite = await page.request.get(new URL('assets/categories/digizero-category-sprite.webp?v=20261218-4', base).href);
  assert.ok(categorySprite.ok(), 'Circular category artwork sprite must load from the repository');
  await page.goto(new URL('index.html?page=product&slug=Config12', base).href, { waitUntil: 'domcontentloaded', timeout: 60000 });
  await page.locator('.dz-product-buy h1').waitFor({ state: 'visible', timeout: 30000 });
  for (const id of ['dz-overview', 'dz-specs', 'dz-warranty', 'dz-reviews']) {
    assert.equal(await page.locator('#' + id).count(), 1, 'Product detail section missing: ' + id);
  }
  assert.ok((await page.locator('.dz-sku').innerText()).includes('DZ-'), 'Real product SKU must appear on the product detail page');
  assert.ok(await page.locator('#dzProductQty').isVisible(), 'Product quantity control must be visible');
  assert.ok(await page.locator('#add').isEnabled(), 'Available product must be addable to cart');
  const reviewFields = page.locator('#reviewComposeFields');
  assert.equal(await reviewFields.isVisible(), false, 'Review composer must start collapsed');
  await page.locator('#reviewComposeTrigger').click();
  assert.ok(await reviewFields.isVisible(), 'Review composer must expand on click');
  await page.locator('#reviewComposeClose').click();
  assert.equal(await reviewFields.isVisible(), false, 'Review composer must collapse on close');
  await page.goto(new URL('index.html', base).href, { waitUntil: 'domcontentloaded', timeout: 60000 });

  await page.goto(new URL('admin.html', base).href, { waitUntil: 'domcontentloaded', timeout: 60000 });
  const adminPreviewRatio = await page.evaluate(() => {
    const row = document.createElement('div');
    row.className = 'store-ad-admin-row';
    row.innerHTML = '<img alt="">';
    document.body.append(row);
    return getComputedStyle(row.querySelector('img')).aspectRatio.replaceAll(' ', '');
  });
  assert.equal(adminPreviewRatio, '16/9', 'Admin advertisement preview must be 16:9');

  await page.evaluate(() => {
    const badge = document.createElement('span');
    badge.id = 'ordersNavCount';
    badge.textContent = '1';
    document.body.append(badge);
    const userId = '00000000-0000-4000-8000-000000000123';
    window.__mockAdminDbState = null;
    window.__mockAdminUpserts = [];
  });
  const harness = `
    const user = { id: '00000000-0000-4000-8000-000000000123' };
    const orders = [];
    const $ = selector => document.querySelector(selector);
    const supabase = {
      from(table) {
        if (table !== 'store_admin_notification_state') throw new Error('Unexpected table in notification test: ' + table);
        const query = {
          select() { return this; },
          eq() { return this; },
          maybeSingle() { return Promise.resolve({ data: window.__mockAdminDbState, error: null }); },
          upsert(payload) {
            window.__mockAdminUpserts.push(payload);
            window.__mockAdminDbState = { orders_last_seen_at: payload.orders_last_seen_at };
            return Promise.resolve({ error: null });
          }
        };
        return query;
      }
    };
    ${readStateCode}
    window.__runAdminNotificationTest = async rows => {
      await loadAdminOrdersSeenState();
      const restored = getAdminOrdersSeenAt();
      const unreadBefore = countUnreadAdminOrders(rows, restored);
      markAdminOrdersRead(rows);
      await new Promise(resolve => setTimeout(resolve, 0));
      return {
        restored,
        unreadBefore,
        readAt: getAdminOrdersSeenAt(),
        local: Number(localStorage.getItem('zc_admin_orders_seen_' + user.id) || 0),
        database: window.__mockAdminDbState?.orders_last_seen_at || null,
        upserts: window.__mockAdminUpserts.length,
        badgeHidden: $('#ordersNavCount')?.hidden === true
      };
    };
  `;
  await page.addScriptTag({ content: harness });

  const baseTime = Date.now();
  const firstOrderAt = baseTime - 30000;
  const firstSeen = firstOrderAt - 5000;
  await page.evaluate(({ firstSeen }) => localStorage.setItem('zc_admin_orders_seen_00000000-0000-4000-8000-000000000123', String(firstSeen)), { firstSeen });
  const firstResult = await page.evaluate(async ({ firstOrderAt }) => {
    return window.__runAdminNotificationTest([
      { id: 'old', status: 'pending_review', created_at: new Date(firstOrderAt - 10000).toISOString() },
      { id: 'new', status: 'pending_review', created_at: new Date(firstOrderAt).toISOString() },
      { id: 'payment', status: 'awaiting_payment', created_at: new Date(firstOrderAt + 1000).toISOString() }
    ]);
  }, { firstOrderAt });
  assert.equal(firstResult.restored, firstSeen, 'A saved local read-state must be restored even if the DB row is absent');
  assert.equal(firstResult.unreadBefore, 1, 'Only newly created pending-review orders count as unread');
  assert.equal(firstResult.readAt, firstOrderAt + 1000, 'Reading the list must advance to the newest rendered pending order timestamp');
  assert.equal(firstResult.local, firstOrderAt + 1000, 'Read state must persist locally');
  assert.equal(firstResult.database, new Date(firstOrderAt + 1000).toISOString(), 'Read state must persist to Supabase');
  assert.equal(firstResult.badgeHidden, true, 'Reading the order list must clear the red badge');

  const secondOrderAt = baseTime - 10000;
  const secondResult = await page.evaluate(async ({ secondOrderAt }) => {
    return window.__runAdminNotificationTest([
      { id: 'seen', status: 'pending_review', created_at: new Date(secondOrderAt - 20000).toISOString() },
      { id: 'newer', status: 'pending_review', created_at: new Date(secondOrderAt).toISOString() }
    ]);
  }, { secondOrderAt });
  assert.equal(secondResult.restored, firstOrderAt + 1000, 'The last read timestamp must survive a new page load');
  assert.equal(secondResult.unreadBefore, 1, 'A later new order must produce a new unread badge');
  assert.equal(secondResult.readAt, secondOrderAt, 'The second read must advance the notification cursor');
  assert.equal(secondResult.local, secondOrderAt, 'The second read must update local storage');
  assert.equal(secondResult.database, new Date(secondOrderAt).toISOString(), 'The second read must update the database state');

  console.log('PASS: inline JavaScript syntax; customer current/rejected status filters; 16:9 storefront/admin advertisement frames; unread badge appears only for newer pending orders, clears on read, and persists across page-load state restoration.');
  await page.close();
} finally {
  await browser.close();
}
