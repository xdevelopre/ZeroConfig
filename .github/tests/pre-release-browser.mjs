import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import { chromium } from 'playwright';

const base = process.env.SITE_URL || 'http://127.0.0.1:4173/';
const adminHtml = fs.readFileSync('admin.html', 'utf8');
const indexHtml = fs.readFileSync('index.html', 'utf8');
const cssText = fs.readFileSync('storefront-reference.css', 'utf8');

for (const [file, html] of [['index.html', indexHtml], ['admin.html', adminHtml]]) {
  const scripts = [...html.matchAll(/<script\\b[^>]*>([\\s\\S]*?)<\\/script>/gi)].map(match => match[1]);
  assert.ok(scripts.length, file + ' must contain an inline application script');
  for (const source of scripts) {
    const wrapped = file === 'admin.html' ? '(async()=>{\\n' + source + '\\n})()' : source;
    new vm.Script(wrapped, { filename: file });
  }
}
assert.match(indexHtml, /storefront-reference\\.css\\?v=14/);
assert.match(indexHtml, /current:\\['pending_review','accepted','awaiting_payment'\\]/);
assert.match(indexHtml, /rejected:\\['rejected'\\]/);
assert.match(adminHtml, /pending_review','awaiting_payment/);
assert.ok(!/aspect-ratio:16\\/6|۱۶:۶|۱۶۰۰×۶۰۰/.test(adminHtml), 'Admin ad preview and guidance must no longer use 16:6');
assert.ok(!/aspect-ratio:16\\/6/.test(cssText), 'Storefront ad CSS must no longer use 16:6');
assert.ok((cssText.match(/aspect-ratio:16\\/9/g) || []).length >= 5, 'All homepage ad frame rules must use 16:9');

const start = adminHtml.indexOf('let adminOrdersLastSeenAt=0;');
const end = adminHtml.indexOf('\\n\\nfunction activateAdminTab', start);
assert.ok(start >= 0 && end > start, 'Admin notification state helpers must be present');
const readStateCode = adminHtml.slice(start, end);
for (const required of ['getAdminOrdersLocalSeenAt', 'loadAdminOrdersSeenState', 'countUnreadAdminOrders', 'markAdminOrdersRead']) {
  assert.ok(readStateCode.includes(required), 'Missing admin read-state helper: ' + required);
}

const browser = await chromium.launch({ headless: true });
try {
  const page = await browser.newPage({ viewport: { width: 390, height: 844 } });
  await page.goto(new URL('index.html', base).href, { waitUntil: 'domcontentloaded', timeout: 60000 });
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
  const firstSeen = baseTime - 60000;
  const firstOrderAt = baseTime - 30000;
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
      { id: 'seen', status: 'pending_review', created_at: new Date(secondOrderAt - 10000).toISOString() },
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
