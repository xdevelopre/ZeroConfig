import assert from "node:assert/strict";
import { chromium } from "playwright";

const baseUrl = process.env.DZ_BASE_URL || "https://xdevelopre.github.io/digizero/";
const assistantHealth = "https://digizero-shopping-assistant.limochat-ai.workers.dev/health";
const browser = await chromium.launch({ headless: true });
const page = await browser.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 1 });
const pageErrors = [];
page.on("pageerror", error => pageErrors.push(error.message));

try {
  // Pages deploy and browser smoke run independently on push; refresh until the new release marker is live.
  let published = false;
  for (let attempt = 0; attempt < 36; attempt++) {
    await page.goto(baseUrl, { waitUntil: "domcontentloaded", timeout: 25000 }).catch(() => null);
    const marker = await page.locator('meta[name="dz-release"]').getAttribute("content").catch(() => "");
    if (marker === "2026.12.19-marketplace-ai-chat") { published = true; break; }
    await page.waitForTimeout(5000);
  }
  assert.ok(published, "New marketplace release was not published to GitHub Pages");

  // Mobile navigation: exactly five links, all on the same row.
  await page.locator("#dzShoppingAssistantFab").waitFor({ state: "visible", timeout: 30000 });
  const mobileLinks = page.locator("nav.mobile-nav a");
  assert.equal(await mobileLinks.count(), 5, "Mobile navigation must contain exactly five links");
  const boxes = await mobileLinks.evaluateAll(elements => elements.map(el => {
    const rect = el.getBoundingClientRect();
    return { top: rect.top, width: rect.width, display: getComputedStyle(el).display };
  }));
  assert.ok(boxes.every(box => box.width > 0 && box.display !== "none"), "All five mobile items must be visible");
  assert.ok(Math.max(...boxes.map(box => box.top)) - Math.min(...boxes.map(box => box.top)) < 3, "Mobile items must share one row");

  // Assistant panel opens and shows current catalog picks.
  await page.locator("#dzShoppingAssistantFab").click();
  await page.locator("#dzShoppingAssistantPanel").waitFor({ state: "visible" });
  await page.locator("#dzShoppingAssistantProducts .dz-shopping-ai-product").first().waitFor({ state: "visible", timeout: 30000 });

  // Category root icons open a dedicated subcategory page.
  await page.goto(baseUrl + "?page=categories", { waitUntil: "domcontentloaded" });
  await page.locator("#categoryList .category-round-tile").first().waitFor({ state: "visible", timeout: 30000 });
  const spriteImage = await page.locator("#categoryList .dz-category-art").first().evaluate(el => getComputedStyle(el).backgroundImage);
  assert.ok(spriteImage.includes("digizero-category-sprite.webp"), "Category icon sprite must be loaded from the category asset folder");
  await page.locator("#categoryList .category-round-tile").first().click();
  await page.waitForFunction(() => new URL(location.href).searchParams.has("category"), null, { timeout: 20000 });
  await page.waitForFunction(() => document.querySelectorAll("#categoryList .category-round-tile").length === 10, null, { timeout: 30000 });
  assert.equal(await page.locator("#categoryList .category-round-tile").count(), 10, "Selected root category must show only its 10 child categories");
  await page.locator("#categoryList .category-round-tile").first().waitFor({ state: "visible", timeout: 30000 });

  // Home has product recommendations but no category logo grid.
  await page.goto(baseUrl, { waitUntil: "domcontentloaded" });
  await page.locator("#featured .offer-product").first().waitFor({ state: "visible", timeout: 30000 });
  assert.equal(await page.locator("#homeCategories").count(), 0, "Category art must not be rendered on the homepage");
  const logo = page.locator("img.brand-logo-full").first();
  if (await logo.count()) {
    await logo.waitFor({ state: "visible" });
    await page.waitForFunction(el => el.complete && el.naturalWidth > 0, await logo.elementHandle(), { timeout: 15000 });
  }

  // Advertising is a large 16:9 frame with a counter and no row of three dots.
  const banner = page.locator("#homeBanner");
  await banner.waitFor({ state: "visible", timeout: 30000 });
  assert.equal(await page.locator("#homeBanner .home-ad-count").count(), 1, "Ad counter should be visible");
  assert.equal(await page.locator("#homeBanner .home-ad-dots").count(), 0, "The three circular ad dots must be removed");
  const adFrame = await page.locator("#homeBanner .home-ad-rotator").evaluate(el => {
    const rect = el.getBoundingClientRect();
    return rect.width / rect.height;
  });
  assert.ok(adFrame > 1.65 && adFrame < 1.9, "Ad image frame should be close to 16:9");

  // Product detail: quantity changes with +/- controls and review composer expands on demand.
  await page.locator("#featured .offer-product a[href*='page=product']").first().click();
  await page.locator("#dzProductQty").waitFor({ state: "visible", timeout: 30000 });
  assert.equal(await page.locator(".dz-product-purchase input[type='number']").count(), 0, "Product quantity must not be a manually editable number input");
  const plus = page.locator("[data-product-qty='1']");
  const qty = page.locator("#dzProductQty");
  const before = await qty.textContent();
  if (await plus.isEnabled()) {
    await plus.click();
    assert.notEqual(await qty.textContent(), before, "The + control must update the visible quantity");
  }
  const reviewTrigger = page.locator("#reviewComposeTrigger");
  await reviewTrigger.waitFor({ state: "visible" });
  assert.equal(await page.locator("#reviewComposeFields").isVisible(), false, "Review form must start collapsed");
  await reviewTrigger.click();
  await page.locator("#reviewComposeFields").waitFor({ state: "visible" });

  // Desktop responsive pass.
  await page.setViewportSize({ width: 1440, height: 1000 });
  await page.goto(baseUrl, { waitUntil: "domcontentloaded" });
  await page.locator("#dzShoppingAssistantFab").waitFor({ state: "visible" });
  assert.equal(await page.locator("nav.mobile-nav").isVisible(), false, "Mobile bottom navigation must stay hidden on desktop");

  // Worker health only; no model inference tokens are consumed in CI.
  const healthResponse = await fetch(assistantHealth);
  assert.equal(healthResponse.status, 200, "Shopping assistant Worker health endpoint should return HTTP 200");
  const health = await healthResponse.json();
  assert.equal(health.service, "digizero-shopping-assistant");

  assert.deepEqual(pageErrors, [], "No uncaught JavaScript errors should occur in the browser flows");
  console.log("PASS: mobile layout, category routing, ad frame, product quantity, review composer, desktop layout, live catalog and Worker health.");
} finally {
  await browser.close();
}
