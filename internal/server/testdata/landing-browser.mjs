// Drives the landing page's buttons for building and syncing, printing what
// it saw as one JSON object, for TestLandingInABrowser to check.
// Playwright is loaded from the directory named by JIGGLE_PLAYWRIGHT.
// -- claude, 2026-11-29
//
// Its argument is the server's URL.  The server builds its site, and
// publishes it to Bunny without the secrets, so a sync fails.
import { createRequire } from "node:module";

const require = createRequire(`${process.env.JIGGLE_PLAYWRIGHT}/`);
const { chromium } = require("playwright");

const [url] = process.argv.slice(2);
const browser = await chromium.launch();
const page = await browser.newPage();

const seen = { errors: [], dialogs: [] };
page.on("pageerror", e => seen.errors.push(String(e)));
page.on("dialog", d => { seen.dialogs.push(d.message()); d.accept(); });

const dd = (name) => page.locator("#site dt", { hasText: name }).locator("xpath=following-sibling::dd[1]");
const settled = () => page.waitForSelector("#site button[data-method='Site/build']:not([disabled])");

await page.goto(url);
seen.before = (await dd("Last build").textContent()).trim();

await page.locator("button", { hasText: "Build" }).click();
await page.waitForFunction(() => /done|failed/.test(document.querySelector("#site dd")?.textContent ?? "")
  && !document.querySelector("#site button[disabled]"), null, { timeout: 15_000 });
await settled();
seen.built = (await dd("Last build").textContent()).trim().split(" at ")[0];
seen.plan = (await dd("To publish").textContent()).trim();
seen.log_says_built = (await page.locator("#site pre").textContent()).includes("public photo(s)");

await page.locator("button", { hasText: "Sync" }).last().click();
await page.waitForFunction(() => /failed/.test([ ...document.querySelectorAll("#site dd") ][1]?.textContent ?? ""),
  null, { timeout: 15_000 });
seen.synced = (await dd("Last sync").textContent()).trim();

await browser.close();
console.log(JSON.stringify(seen));
