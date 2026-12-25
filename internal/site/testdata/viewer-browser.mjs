// Opens the full-screen viewer, steps through some photos and closes it,
// printing where that left the browser as one JSON object, for
// TestViewerInABrowser to check.  Playwright is loaded from the directory
// named by JIGGLE_PLAYWRIGHT.  -- claude, 2026-12-25
//
// Its arguments are the site's URL, the page to open the viewer on, how
// many photos to step forward, and how to close it: "escape", "button" or
// "back".
import { createRequire } from "node:module";

const require = createRequire(`${process.env.JIGGLE_PLAYWRIGHT}/`);
const { chromium } = require("playwright");

const [url, start, steps, how] = process.argv.slice(2);
const browser = await chromium.launch();
const page = await browser.newPage();

const seen = { errors: [] };
page.on("pageerror", e => seen.errors.push(String(e)));

const path = () => new URL(page.url()).pathname;

await page.goto(`${url}/albums/`);
await page.goto(url + start);
await page.locator(".viewer-open").click();

// The count is in the caption only once the album's list has loaded.
const count = page.locator(".viewer-count");
await count.waitFor({ state: "attached" });
const first = parseInt(await count.textContent());
for (let i = 1; i <= Number(steps); i++) {
  await page.keyboard.press("ArrowRight");
  await page.waitForFunction(
    n => parseInt(document.querySelector(".viewer-count").textContent) === n, first + i);
}

if (how === "escape")      await page.keyboard.press("Escape");
else if (how === "button") await page.locator(".viewer-close").click();
else                       await page.evaluate(() => history.back());

await page.waitForFunction(() => !document.querySelector(".viewer"));
// Closing may go on to load another page, which takes a moment to start.
await page.waitForTimeout(300);
await page.waitForLoadState();

seen.path  = path();
seen.title = (await page.locator("h1").first().textContent()).trim();

await page.goBack();
seen.back = path();

await browser.close();
console.log(JSON.stringify(seen));
