import assert from "node:assert/strict";
import { chromium } from "playwright";

const baseUrl = process.env.DZ_BASE_URL || "https://xdevelopre.github.io/digizero/";
const assistantHealth = "https://digizero-shopping-assistant.limochat-ai.workers.dev/health";
const browser = await chromium.launch({ headless: true });
const page = await browser.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 1 });
const pageErrors = [];
const consoleErrors = [];
page.on("pageerror", error => pageErrors.push(error.message));
page.on("console", message => { if (message.type() === "error") consoleErrors.push(message.text()); });

try {
  // Pages deploy and browser smoke run independently on push; refresh until the new release marker is live.
  let published = false;
  for (let attempt = 0; attempt < 36; attempt++) {
    const releaseCheckUrl = new URL(baseUrl);
    releaseCheckUrl.searchParams.set("dz-release-check", "20261219-cors-categories-v3");
    await page.goto(releaseCheckUrl.href, { waitUntil: "domcontentloaded", timeout: 25000 }).catch(() => null);
    const marker = await page.locator('meta[name="dz-release"]').getAttribute("content").catch(() => "");
    if (marker === "2026.12.19-marketplace-ai-cors-categories-v4") { published = true; break; }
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

  // Assistant opens as a true full-screen workspace and shows live catalog picks.
  await page.locator("#dzShoppingAssistantFab").click();
  await page.locator("#dzShoppingAssistantPanel").waitFor({ state: "visible" });
  const mobileAiFrame = await page.locator("#dzShoppingAssistantPanel").evaluate(el => {
    const rect = el.getBoundingClientRect();
    return { x: rect.x, y: rect.y, width: rect.width, height: rect.height, viewportWidth: innerWidth, viewportHeight: innerHeight };
  });
  assert.equal(mobileAiFrame.x, 0, "AI page must start at the left edge on mobile");
  assert.equal(mobileAiFrame.y, 0, "AI page must start at the top edge on mobile");
  assert.ok(Math.abs(mobileAiFrame.width - mobileAiFrame.viewportWidth) < 2 && Math.abs(mobileAiFrame.height - mobileAiFrame.viewportHeight) < 2, "AI page must fill the mobile viewport");
  await page.locator("#dzShoppingAssistantProducts .dz-shopping-ai-product").first().waitFor({ state: "visible", timeout: 30000 });
  await page.locator("#dzShoppingAssistantInput").fill("از میان کالاهای موجود یک گزینه مناسب معرفی کن.");
  await page.locator("#dzShoppingAssistantForm button[type='submit']").click();
  await page.locator(".dz-shopping-ai-thinking").waitFor({ state: "visible", timeout: 5000 });
  await page.locator(".dz-shopping-ai-thinking").waitFor({ state: "hidden", timeout: 60000 });
  await page.waitForFunction(() => document.querySelectorAll(".dz-shopping-ai-message:not(.user)").length >= 2, null, { timeout: 10000 });
  const aiReply = await page.locator(".dz-shopping-ai-message:not(.user)").last().textContent();
  assert.ok(aiReply && !aiReply.includes("ارتباط با دستیار خرید برقرار نشد"), "Live Worker must answer from the storefront browser origin");
  await page.locator(".dz-shopping-ai-close").click();

  // Category root icons open a dedicated subcategory page.
  await page.goto(baseUrl + "?page=categories", { waitUntil: "domcontentloaded" });
  await page.locator("#categoryList .category-round-tile").first().waitFor({ state: "visible", timeout: 30000 });
  const spriteImage = await page.locator("#categoryList .dz-category-art").first().evaluate(el => getComputedStyle(el).backgroundImage);
  assert.ok(spriteImage.includes("digizero-category-sprite.webp"), "Category icon sprite must be loaded from the category asset folder");
  await page.locator("#categoryList .category-round-tile").first().click();
  await page.waitForFunction(() => new URL(location.href).searchParams.has("category"), null, { timeout: 20000 });
  await page.waitForFunction(() => document.querySelectorAll("#categoryList .category-round-tile").length === 10, null, { timeout: 30000 });
  assert.equal(await page.locator("#categoryList .category-round-tile").count(), 10, "Selected root category must show only its 10 child categories");
  await page.locator("#categoryDirectProducts").waitFor({ state: "visible", timeout: 30000 });
  await page.waitForFunction(() => document.querySelectorAll("#categoryDirectProductsGrid .product-card").length >= 4, null, { timeout: 30000 });
  assert.ok(await page.locator("#categoryDirectProductsGrid .product-card").count() >= 4, "Root category must aggregate products assigned to its subcategories");
  const populatedChild = page.locator('#categoryList .dz-subcategory-tile[href*="7167123d-d741-416b-a614-51183a17b1e0"]');
  await populatedChild.waitFor({ state: "visible", timeout: 10000 });
  await populatedChild.click();
  await page.waitForURL(/page=catalog&category=7167123d-d741-416b-a614-51183a17b1e0/, { timeout: 20000 });
  await page.locator("#items").waitFor({ state: "attached", timeout: 10000 });
  await page.waitForTimeout(1500);
  const populatedChildDebug = await page.evaluate(() => ({
    url: location.href,
    title: document.querySelector("#catalogTitle")?.textContent,
    resultCount: document.querySelector("#catalogResultCount")?.textContent,
    cards: document.querySelectorAll("#items .product-card").length,
    itemsText: document.querySelector("#items")?.innerText?.slice(0, 500),
    pageText: document.querySelector("#app")?.innerText?.slice(0, 900)
  }));
  assert.ok(populatedChildDebug.cards > 0, "Selected VLESS subcategory must show its products: " + JSON.stringify({ ...populatedChildDebug, consoleErrors }));

  // Home has product recommendations but no category logo grid.
  await page.goto(baseUrl, { waitUntil: "domcontentloaded" });
  await page.locator("#featured .offer-product").first().waitFor({ state: "visible", timeout: 30000 });
  assert.equal(await page.locator("#homeCategories").count(), 0, "Category art must not be rendered on the homepage");
  const logo = page.locator("img.brand-logo-full").first();
  if (await logo.count()) {
    await logo.waitFor({ state: "visible" });
    await page.waitForFunction(el => el.complete && el.naturalWidth > 0, await logo.elementHandle(), { timeout: 15000 });
  }

  // Advertising shows only a large 16:9 image: no counter, caption, arrows or indicator dots.
  const banner = page.locator("#homeBanner");
  await banner.waitFor({ state: "visible", timeout: 30000 });
  assert.equal(await page.locator("#homeBanner .home-ad-count").count(), 0, "Ad counter must not be shown");
  assert.equal(await page.locator("#homeBanner .home-ad-control").count(), 0, "Ad previous/next arrows must not be shown");
  assert.equal(await page.locator("#homeBanner .home-ad-dots").count(), 0, "Ad indicator dots must not be shown");
  assert.equal(await page.locator("#homeBanner .home-ad-caption").count(), 0, "Only the advertisement image must be shown");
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
  await page.locator("#dzShoppingAssistantFab").click();
  await page.locator("#dzShoppingAssistantPanel").waitFor({ state: "visible" });
  const desktopAiFrame = await page.locator("#dzShoppingAssistantPanel").evaluate(el => {
    const rect = el.getBoundingClientRect();
    return { width: rect.width, height: rect.height, viewportWidth: innerWidth, viewportHeight: innerHeight };
  });
  assert.ok(Math.abs(desktopAiFrame.width - desktopAiFrame.viewportWidth) < 2 && Math.abs(desktopAiFrame.height - desktopAiFrame.viewportHeight) < 2, "AI page must fill the desktop viewport");
  await page.locator(".dz-shopping-ai-close").click();

  // The browser interaction above already performs one real model inference.
  // Verify service health and the CORS allowlist here without a duplicate AI request.
  const healthResponse = await fetch(assistantHealth);
  assert.equal(healthResponse.status, 200, "Shopping assistant Worker health endpoint should return HTTP 200");
  const health = await healthResponse.json();
  assert.equal(health.service, "digizero-shopping-assistant");

  const chatEndpoint = assistantHealth.replace("/health", "/chat");
  const allowedPreflight = await fetch(chatEndpoint, {
    method: "OPTIONS",
    headers: {
      "Origin": "https://xdevelopre.github.io",
      "Access-Control-Request-Method": "POST",
      "Access-Control-Request-Headers": "content-type"
    }
  });
  assert.equal(allowedPreflight.status, 204, "Allowed storefront CORS preflight should return HTTP 204");
  assert.equal(allowedPreflight.headers.get("access-control-allow-origin"), "https://xdevelopre.github.io");

  const blockedPreflight = await fetch(chatEndpoint, {
    method: "OPTIONS",
    headers: {
      "Origin": "https://untrusted.example",
      "Access-Control-Request-Method": "POST",
      "Access-Control-Request-Headers": "content-type"
    }
  });
  assert.equal(blockedPreflight.status, 204, "Blocked CORS preflight still returns an empty OPTIONS response");
  assert.notEqual(blockedPreflight.headers.get("access-control-allow-origin"), "https://untrusted.example",
    "Untrusted origins must not receive Access-Control-Allow-Origin");

  assert.deepEqual(pageErrors, [], "No uncaught JavaScript errors should occur in the browser flows");
  console.log("PASS: mobile layout, category routing, ad frame, product quantity, review composer, desktop layout, live catalog, Worker health and CORS.");
} finally {
  await browser.close();
}
