// Drives the uploader that jiggle serves, printing what it saw as one JSON
// object, for TestUploadInABrowser to check.  Playwright is loaded from the
// directory named by JIGGLE_PLAYWRIGHT.  -- claude, 2026-11-29
//
// Its arguments are the server's URL and the path of a real JPEG.  It
// chooses four files, as the page's button would: the JPEG; the same
// JPEG under another name, which is already being imported by the time
// it's sent; the JPEG cut short, which uploads and then fails to import;
// and a text file, which is no photo at all.  A real drag and drop isn't
// something Playwright can make, so that's checked by hand.
import { createRequire } from "node:module";
import { readFileSync } from "node:fs";

const require = createRequire(`${process.env.JIGGLE_PLAYWRIGHT}/`);
const { chromium } = require("playwright");

const [url, jpegPath] = process.argv.slice(2);
const jpeg = readFileSync(jpegPath);

const browser = await chromium.launch();
const page = await browser.newPage();

const seen = { errors: [] };
page.on("pageerror", e => seen.errors.push(String(e)));

await page.goto(`${url}/upload/`);
await page.locator("#pick").setInputFiles([
  { name: "a.jpg", mimeType: "image/jpeg", buffer: jpeg },
  { name: "b.jpg", mimeType: "image/jpeg", buffer: jpeg.subarray(0, jpeg.length / 8) },
  { name: "notes.txt", mimeType: "text/plain", buffer: Buffer.from("not a photo\n") },
  { name: "a-again.jpg", mimeType: "image/jpeg", buffer: jpeg },
]);

// Wait until no file is still on its way.
await page.waitForFunction(() => {
  const rows = [ ...document.querySelectorAll("#items li") ];
  return rows.length === 4 && rows.every(r => !/^(waiting|uploading|importing)$/.test(r.className));
}, null, { timeout: 30_000 });

const rows = () => page.$$eval("#items li", lis => lis.map(li => ({
  name: li.querySelector(".name").textContent,
  state: li.className,
  says: li.querySelector(".state").textContent,
  href: li.querySelector("a.name")?.getAttribute("href") ?? null,
  thumb: !!li.querySelector("img.thumb"),
})));

seen.rows = await rows();
seen.summary = await page.locator("#summary").textContent();
seen.title = await page.title();

await page.locator("#clear").click();
seen.after_clear = await rows();
seen.clear_disabled = await page.locator("#clear").isDisabled();

await browser.close();
console.log(JSON.stringify(seen));
