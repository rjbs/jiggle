// The uploader: a page to drop photos on, which uploads each file and
// imports it, pending, and follows it until the server has made its
// renditions.  Once a file has been imported, the server finishes without
// the page.  What's decided here is in model.mjs.  -- claude, 2026-11-29

import { Client } from "/editor/jmap.mjs";
import {
  describe, FINAL, followed, imported, isSafeToLeave, modifiedAt, takeFromFolder, tally,
} from "/upload/model.mjs";

const CAPABILITY = "https://semiotic.systems/jmap/jiggle";
const CORE = "urn:ietf:params:jmap:core";

// How many files are uploaded at once.
const AT_ONCE = 2;

const $ = (sel) => document.querySelector(sel);

let jmap;
let maxSizeUpload = Infinity;

// The items, in the order they were dropped.  Each is a plain object, as
// model.mjs makes them, with its file and a key of its own; rows holds the
// element that shows each, by key.
let items = [];
const rows = new Map();
let nextKey = 1;
let uploading = 0;

function el(tag, attrs = {}, ...children) {
  const e = document.createElement(tag);
  for (const [ k, v ] of Object.entries(attrs)) {
    if (k === "text") e.textContent = v;
    else if (v !== null && v !== undefined) e.setAttribute(k, v);
  }
  e.append(...children);
  return e;
}

function problem(text) {
  const p = $("#problem");
  p.textContent = text ?? "";
  p.hidden = !text;
}

// --- Showing items -------------------------------------------------------

function render(item) {
  let row = rows.get(item.key);
  if (!row) {
    row = el("li");
    rows.set(item.key, row);
    $("#items").append(row);
  }
  row.className = item.state;

  const thumb = item.thumb
    ? el("img", { class: "thumb", src: jmap.blobUrl(item.thumb, "h480.webp", "image/webp"), alt: "" })
    : el("div", { class: "thumb" });
  const name = item.photoId
    ? el("a", { class: "name", href: `/editor/?q=${encodeURIComponent(`id:${item.photoId}`)}`, text: item.name })
    : el("span", { class: "name", text: item.name });
  const state = el("span", { class: "state", text: describe(item), title: describe(item) });
  if (item.state === "uploading") state.append(el("progress", { max: item.total || 1, value: item.loaded || 0 }));

  row.replaceChildren(thumb, name, el("div", {}, state));
}

function summarize() {
  const n = tally(items);
  const parts = [];
  const say = (state, words) => { if (n[state]) parts.push(`${n[state]} ${words}`); };
  say("waiting", "waiting");
  say("uploading", "uploading");
  say("importing", "importing");
  say("done", "imported");
  say("exists", "already in the library");
  const bad = (n.unusable ?? 0) + (n.failed ?? 0) + (n.unsent ?? 0) + (n.tooLarge ?? 0);
  if (bad) parts.push(`${bad} not imported`);
  $("#summary").textContent = parts.join(", ");
  $("#clear").disabled = !items.some(i => FINAL.has(i.state));
}

// update replaces the item with the given key with what change makes of
// it, an object of new values or a function of the item, and shows it.  An
// item that has been cleared away is left so.
function update(key, change) {
  const i = items.findIndex(x => x.key === key);
  if (i < 0) return null;
  const item = items[i];
  const next = typeof change === "function" ? change(item) : { ...item, ...change };
  items[i] = next;
  render(next);
  summarize();
  return next;
}

// --- Taking files --------------------------------------------------------

function add(files) {
  for (const file of files) {
    const item = {
      key: nextKey++, file, name: file.name, size: file.size, lastModified: file.lastModified, state: "waiting",
    };
    if (file.size > maxSizeUpload) item.state = "tooLarge";
    items.push(item);
    render(item);
  }
  summarize();
  pump();
}

// A dropped folder's entries come in batches, until one is empty.
async function readFolder(dir) {
  const reader = dir.createReader();
  const all = [];
  for (;;) {
    const batch = await new Promise((ok, fail) => reader.readEntries(ok, fail));
    if (batch.length === 0) break;
    all.push(...batch);
  }
  const files = takeFromFolder(all).sort((a, b) => a.name.localeCompare(b.name));
  return Promise.all(files.map(entryFile));
}

function entryFile(entry) {
  return new Promise((ok, fail) => entry.file(ok, fail));
}

async function dropped(dt) {
  // The entries must be taken before anything is awaited: the drop's data
  // is gone once its handler returns.
  const entries = [ ...dt.items ].map(i => i.webkitGetAsEntry?.()).filter(Boolean);
  if (entries.length === 0) return add([ ...dt.files ]);
  try {
    for (const entry of entries) {
      add(entry.isDirectory ? await readFolder(entry) : [ await entryFile(entry) ]);
    }
  } catch (e) {
    problem(`Couldn't read what was dropped: ${e.message || e}`);
  }
}

// --- Uploading and importing --------------------------------------------

function pump() {
  while (uploading < AT_ONCE) {
    const next = items.find(i => i.state === "waiting");
    if (!next) return;
    uploading++;
    update(next.key, { state: "uploading", loaded: 0, total: next.size });
    send(next.key).finally(() => { uploading--; pump(); });
  }
}

async function send(key) {
  let blobId;
  try {
    blobId = await upload(key);
  } catch (e) {
    update(key, { state: "unsent", error: e.message, file: null });
    return;
  }
  const item = update(key, { file: null });
  if (!item) return;
  const modified = modifiedAt(item.lastModified, new Date(item.lastModified).getTimezoneOffset());
  let now;
  try {
    const [ got ] = await jmap.request([ [ "Photo/import", {
      photos: { f: { blobId, name: item.name, modified } },
    } ] ]);
    now = update(key, (i) => imported(i, got.created?.f, got.notCreated?.f));
  } catch (e) {
    update(key, { state: "unsent", error: e.message });
    return;
  }
  if (now?.state === "importing") follow();
}

// upload sends an item's file, reporting its progress, and gives the blob
// id the server answers with.  It's an XMLHttpRequest because fetch can't
// say how much of a request it has sent.
function upload(key) {
  const file = items.find(i => i.key === key).file;
  const url = jmap.session.uploadUrl.replace("{accountId}", encodeURIComponent(jmap.accountId));
  return new Promise((ok, fail) => {
    const xhr = new XMLHttpRequest();
    xhr.open("POST", url);
    xhr.setRequestHeader("Content-Type", file.type || "application/octet-stream");
    xhr.upload.addEventListener("progress", (e) => {
      if (e.lengthComputable) update(key, { loaded: e.loaded, total: e.total });
    });
    xhr.addEventListener("load", () => {
      let body = {};
      try { body = JSON.parse(xhr.responseText); } catch {}
      if (xhr.status >= 200 && xhr.status < 300 && body.blobId) ok(body.blobId);
      else fail(new Error(body.detail || `the server answered ${xhr.status}`));
    });
    xhr.addEventListener("error", () => fail(new Error("the upload was cut off")));
    xhr.send(file);
  });
}
// --- Following imports ---------------------------------------------------

let following = false;
let followAgain = false;

// follow looks at every photo still importing, and moves each item on as
// its photo has.  It's called whenever photos change; calls that come
// while it's looking make it look once more when it's done.
async function follow() {
  if (following) { followAgain = true; return; }
  following = true;
  try {
    do {
      followAgain = false;
      const waiting = items.filter(i => i.state === "importing");
      if (waiting.length === 0) break;
      const got = await jmap.getAll("Photo", [ ...new Set(waiting.map(i => i.photoId)) ],
        [ "blobId", "importJob", "renditions" ]);
      const byId = new Map(got.list.map(p => [ p.id, p ]));
      for (const item of waiting) {
        update(item.key, (i) => i.state === "importing" ? followed(i, byId.get(i.photoId) ?? null) : i);
      }
    } while (followAgain);
    problem(null);
  } catch (e) {
    problem(`Couldn't hear how imports are going: ${e.message}`);
  } finally {
    following = false;
  }
}

// --- The page ------------------------------------------------------------

function wire() {
  const drop = $("#drop");
  drop.addEventListener("dragover", (e) => { e.preventDefault(); drop.classList.add("over"); });
  drop.addEventListener("dragleave", () => drop.classList.remove("over"));
  drop.addEventListener("drop", (e) => {
    e.preventDefault();
    drop.classList.remove("over");
    dropped(e.dataTransfer);
  });

  // A file dropped anywhere else would be opened by the browser in place
  // of the page.
  window.addEventListener("dragover", (e) => e.preventDefault());
  window.addEventListener("drop", (e) => e.preventDefault());

  $("#pick").addEventListener("change", (e) => {
    add([ ...e.target.files ]);
    e.target.value = "";
  });

  $("#clear").addEventListener("click", () => {
    for (const item of items.filter(i => FINAL.has(i.state))) {
      rows.get(item.key)?.remove();
      rows.delete(item.key);
    }
    items = items.filter(i => !FINAL.has(i.state));
    summarize();
  });

  window.addEventListener("beforeunload", (e) => {
    if (!isSafeToLeave(items)) e.preventDefault();
  });
}

async function start() {
  wire();
  try {
    jmap = await Client.connect(CAPABILITY);
  } catch (e) {
    problem(`Couldn't reach the server: ${e.message}`);
    return;
  }
  maxSizeUpload = jmap.session.capabilities[CORE]?.maxSizeUpload ?? Infinity;
  jmap.watch((changed) => { if (changed.Photo) follow(); });
}

start();
