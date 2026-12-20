import { createHash } from "node:crypto";
import assert from "node:assert/strict";
import { mkdir } from "node:fs/promises";
import { chromium } from "playwright";

// This suite is for the local split build with a disposable seeded Laravel DB.
const env = process.env;
const base = new URL(env.FAJR_TEST_ORIGIN || "http://127.0.0.1:3015");
assert(["localhost", "127.0.0.1"].includes(base.hostname), "Local fixture required");
const path = env.ADMIN_SECRET_PATH || "fajr-ui-local-demo";
assert(/^[a-zA-Z0-9_-]+$/.test(path));
assert(env.FAJR_TEST_LOGIN && env.FAJR_TEST_PASSWORD, "Set the fixture login and password");
const out = env.FAJR_TEST_SCREENSHOTS;
if (out) await mkdir(out, { recursive: true });

const browser = await chromium.launch({ executablePath: env.CHROMIUM_BIN || undefined });
const issues = [];
try {
  const page = await browser.newPage({ viewport: { width: 1366, height: 850 }, locale: "ar-JO" });
  page.setDefaultTimeout(16000);
  page.on("pageerror", (e) => issues.push(e.message));
  page.on("response", (r) => {
    if (r.url().includes("/api/v1/") && r.status() >= 400) issues.push(`${r.status()} ${new URL(r.url()).pathname}`);
  });
  await page.route("**/*", (route) => {
    const url = new URL(route.request().url());
    const externalMap = env.FAJR_TEST_TILES === "1" && route.request().resourceType() === "image" &&
      ["https://tile.openstreetmap.org", "https://server.arcgisonline.com"].includes(url.origin);
    return url.origin === base.origin || externalMap ? route.continue() : route.abort();
  });
  async function check(name) {
    await page.evaluate(() => document.fonts.ready);
    await page.waitForFunction(() => document.getAnimations().every((a) =>
      a.effect?.getTiming().iterations === Infinity || a.playState !== "running" ||
      a.effect?.getComputedTiming().endTime > 1000));
    const overflow = await page.evaluate(() => document.documentElement.scrollWidth - innerWidth);
    assert.equal(overflow, 0, name + " viewport overflow");
    if (out) await page.screenshot({ path: `${out}/${name}.png`, animations: "disabled" });
    if (name.endsWith("window")) {
      console.log(await page.title(), page.url());
      assert((await page.locator("main").innerText()).length>50);
    }
    console.log("OK", name);
  }
  const button = (name) => page.getByRole("button", { name, exact: true });
  const narrow = () => page.setViewportSize({ width: 320, height: 640 });
  const wide = () => page.setViewportSize({ width: 1366, height: 850 });
  const apk = Buffer.alloc(1048592, 7);
  const manifest = {
    file_name: "fajr-v1.2.3.apk", latest_file_name: "fajr-latest.apk",
    versioned_url: "/downloads/fajr-v1.2.3.apk", download_url: "/downloads/fajr-latest.apk",
    min_android: "Android 7.0+ (API 24)", version_name: "1.2.3", build_number: 4, size_bytes: apk.length, size_mb: "24 MB",
    commit_short: "local", sha256: createHash("sha256").update(apk).digest("hex"), built_at_utc: "2026-03-10T02:10:30Z",
  };
  let valid = false;
  await page.route("**/downloads/release.json", (route) => route.fulfill({
    json: valid ? manifest : { ...manifest, versioned_url: "https://invalid.example/file.apk" },
  }));
  await page.goto(base.href);
  await button("إعادة التحقق").waitFor();
  assert.equal(await page.locator("a[download]").count(), 0);
  assert(await button("نسخ الرابط").isDisabled());
  await check("download-unavailable");
  valid = true;
  await button("إعادة التحقق").click();
  await page.locator('a[href="/downloads/fajr-v1.2.3.apk"]').first().waitFor();
  await check("download");
  await narrow();
  await check("download-small");
  let corrupt = true;
  let retries = 0;
  await page.route("**/downloads/fajr-v1.2.3.apk", (route) => {
    const [, from, to] = route.request().headers().range.match(/^bytes=(\d+)-(\d+)$/);
    if (!corrupt && from === "0" && retries++ === 0) return route.abort();
    const body = Buffer.from(apk.subarray(Number(from), Number(to) + 1));
    if (corrupt) body[0] = 0;
    return route.fulfill({ status: 206, body, headers: {
      "Content-Range": `bytes ${from}-${to}/${apk.length}`,
    } });
  });
  const start = page.getByRole("button", { name: /تحميل التطبيق الآن/ });
  await start.click();
  await page.getByText(/تعذّر تنزيل الملف والتحقق منه/).waitFor();
  assert.equal(await page.locator('a[href^="blob:"]').count(), 0);
  corrupt = false;
  await start.click();
  const save = page.getByRole("link", { name: /حفظ الملف بعد التحقق/ });
  await save.waitFor();
  assert.equal(retries, 2);
  const [download] = await Promise.all([page.waitForEvent("download"), save.click()]);
  assert.equal(download.suggestedFilename(), manifest.file_name);
  assert.equal(await download.failure(), null);
  await check("download-verified");
  await page.context().grantPermissions(["clipboard-read", "clipboard-write"], { origin: base.origin });
  await button("نسخ الرابط").click();
  await button("تم النسخ").waitFor();
  assert.equal(await page.evaluate(() => navigator.clipboard.readText()), base.origin + manifest.download_url);
  await page.goto(base.origin + "/privacy/");
  await page.getByRole("heading", { level: 1 }).waitFor();
  await check("privacy");
  await page.goto(base.origin + "/download/");
  await page.locator("a[download]").first().waitFor();
  await check("download-route");
  await wide();
  await page.goto(`${base.origin}/${path}/`);
  await page.locator("#admin-login-identifier").waitFor();
  await check("login");
  await page.locator("#admin-login-identifier").fill(env.FAJR_TEST_LOGIN);
  await page.locator("#admin-login-password").fill(env.FAJR_TEST_PASSWORD);
  if (env.ADMIN_GATE_KEY) {
    const gate = page.locator("#admin-login-gate");
    assert(await gate.isVisible());
    assert(await gate.evaluate((el) => el.validity.valueMissing));
    await page.locator('input[name="gate"]').fill(env.ADMIN_GATE_KEY);
  }
  await page.locator('button[type="submit"]').click();
  const nav = page.locator("#admin-sidebar-nav a");
  await nav.first().waitFor();
  await page.getByText("تم التسجيل اليوم", { exact: true }).first().waitFor();
  assert.equal(await nav.count(), 8);
  await nav.nth(6).click();
  await page.getByRole("button", {name: "إضافة مسجد من الخريطة"}).click();
  await page.reload();
  await page.getByRole("dialog").waitFor();
  assert.equal(new URL(page.url()).hash, "#mosques/new");
  const place = page.getByLabel("بحث عن مكان على الخريطة");
  await place.fill("31.95, 35.92");
  await place.press("Enter");
  await page.getByText("31.950000, 35.920000").waitFor();
  await page.locator('[role="dialog"] .leaflet-marker-icon').first().waitFor();
  if (env.FAJR_TEST_TILES === "1") {
    await page.locator('[role="dialog"] img.leaflet-tile-loaded').first().waitFor({ timeout: 30000 });
    await page.waitForLoadState("networkidle");
  }
  await check("mosque-location");
  await page.keyboard.press("Escape");
  await page.getByRole("dialog").waitFor({state:"hidden"});
  await nav.nth(2).click();
  await page.goBack();
  await page.locator('#admin-sidebar-nav a[href="#mosques"][aria-current="page"]').waitFor();
  await page.reload();
  await page.getByRole("button", {name: "إضافة مسجد من الخريطة"}).waitFor();
  await nav.first().click();
  await page.getByRole("button",{name:"تبديل المظهر"}).click();
  await check("dark");
  await page.getByRole("button",{name:"تبديل المظهر"}).click();
  // One temporarily unavailable endpoint must not hide the rest of the console.
  const pathToAudit = "**/admin/audit-chain";
  await page.route(pathToAudit, (route) => route.abort());
  await page.getByRole("main").getByRole("button", { name: /تحديث/ }).first().click();
  await button("إعادة المحاولة").waitFor();
  assert(await page.getByText("تم التسجيل اليوم", { exact: true }).first().isVisible());
  await check("partial-refresh");
  await page.unroute(pathToAudit);
  await button("إعادة المحاولة").click();
  await page.getByRole("main").getByRole("button", { name: /تحديث/, disabled: false }).first().waitFor();
  assert.equal(await button("إعادة المحاولة").count(), 0);
  const menu = page.locator('button[aria-controls="mobile-sections"]');
  for (const small of [false, true]) {
    const prefix = small ? "compact-" : "desktop-";
    if (small) {
      await page.emulateMedia({ reducedMotion: "reduce" });
      await narrow();
      await menu.click();
      await page.keyboard.press("Escape");
      assert.equal(await page.locator("dialog[open]").count(), 0);
      assert(await menu.evaluate((el) => document.activeElement === el));
    }
    for (let i = 0; i < 8; i++) {
      if (small) await menu.click();
      const item = (small ? page.locator("#mobile-sections a") : nav).nth(i);
      await item.click();
      await page.waitForFunction(() => document.activeElement?.tagName === "H1");
      assert.equal(await nav.nth(i).getAttribute("aria-current"), "page");
      await page.waitForLoadState("networkidle");
      if (i === 6 && env.FAJR_TEST_TILES === "1") {
        await page.locator("img.leaflet-tile-loaded").first().waitFor({timeout:30000});
        await page.waitForLoadState("networkidle");
      }
      await check(prefix + i);
      const duration=page.locator('input[name="duration"]').first();
      if (await duration.count()) {
        const previous=await duration.inputValue();
        assert.equal(previous,small ? "52":"45");
        const changed=small ? "45":"52";
        await duration.fill(changed);
        const saved=page.waitForResponse(r=>r.request().method()==="PATCH" && r.url().includes("/admin/campaigns/"));
        await button("حفظ المدة").first().click();
        assert.equal((await saved).status(),200);
        await page.getByText(changed+" د",{exact:true}).first().waitFor();
        await page.locator('input[name="duration"]').first().evaluate(el=>el.scrollIntoView({block:"center"}));
        await check(prefix+"window");
      }
      if (i !== 2) continue;
      const search = page.getByPlaceholder("بحث بالاسم أو الكود...");
      const edit = button(small ? "تعديل / حذف" : "تعديل");
      await edit.first().waitFor();
      const query = page.waitForResponse((r) => r.url().includes("/admin/users?") && r.url().includes("nomatch"));
      await search.fill("nomatch");
      await query;
      await edit.first().waitFor({ state: "hidden" });
      await search.clear();
      await edit.first().waitFor();
      const trigger = edit.last();
      await trigger.click();
      const drawer = page.getByRole("dialog");
      await drawer.waitFor();
      const danger = button("حذف الحساب نهائياً");
      await danger.waitFor();
      await check(prefix + "drawer");
      if (await danger.isEnabled()) {
        await danger.click();
        await page.getByRole("alertdialog").waitFor();
        await check(prefix + "confirm");
        for (let i = 0; i < 5; i++) {
          await page.keyboard.press("Tab");
          assert(await page.getByRole("alertdialog").evaluate((el) => el.contains(document.activeElement)));
        }
        await page.keyboard.press("Escape");
        await page.getByRole("alertdialog").waitFor({ state: "hidden" });
        assert(await drawer.isVisible());
      }
      await page.keyboard.press("Escape");
      await drawer.waitFor({ state: "hidden" });
      assert(await trigger.evaluate((el) => document.activeElement === el));
    }
  }
  await menu.click();
  const logout = page.waitForResponse((r) => r.url().endsWith("/auth/logout"));
  await button("تسجيل الخروج").click();
  assert.equal((await logout).status(), 200);
  await page.locator("#admin-login-password").waitFor();
  assert.equal(await page.locator("#admin-login-password").inputValue(), "");
  await page.reload();
  await page.locator("#admin-login-identifier").waitFor();
  await check("signed-out");
  assert.deepEqual(issues, []);
} finally {
  await browser.close();
}
