// Tests of the uploader's model, share/upload/model.mjs.  Run by go test
// (see editor_node_test.go), with node's own test runner.
// -- claude, 2026-11-29
import assert from "node:assert/strict";
import { test } from "node:test";

import {
  describe, followed, imported, isSafeToLeave, LARGE, modifiedAt, takeFromFolder,
} from "../../../share/upload/model.mjs";

function folderTakes(desc, entries, want) {
  test(`folder: ${desc}`, () => {
    assert.deepEqual(takeFromFolder(entries).map(e => e.name), want);
  });
}

folderTakes("files, in order",
  [ { name: "IMG_1.JPG", isFile: true }, { name: "IMG_2.MOV", isFile: true } ],
  [ "IMG_1.JPG", "IMG_2.MOV" ]);
folderTakes("no dotfiles",
  [ { name: ".DS_Store", isFile: true }, { name: "IMG_1.JPG", isFile: true } ],
  [ "IMG_1.JPG" ]);
folderTakes("no folders",
  [ { name: "edited", isFile: false }, { name: "IMG_1.JPG", isFile: true } ],
  [ "IMG_1.JPG" ]);
folderTakes("sidecars are taken, for the server to judge",
  [ { name: "IMG_1.AAE", isFile: true } ],
  [ "IMG_1.AAE" ]);

function stampIs(desc, ms, offsetMinutes, want) {
  test(`modified: ${desc}`, () => assert.equal(modifiedAt(ms, offsetMinutes), want));
}

const july = Date.UTC(2026, 6, 17, 21, 23, 17);
stampIs("in UTC", july, 0, "2026-07-17T21:23:17Z");
stampIs("west of UTC", july, 240, "2026-07-17T17:23:17-04:00");
stampIs("east of UTC", july, -60, "2026-07-17T22:23:17+01:00");
stampIs("a half hour off", july, -330, "2026-07-18T02:53:17+05:30");
stampIs("across midnight", Date.UTC(2026, 0, 1, 2, 0, 0), 300, "2025-12-31T21:00:00-05:00");

function importLeaves(desc, created, notCreated, want) {
  test(`import: ${desc}`, () => {
    const item = { name: "IMG_1.JPG", state: "uploading" };
    assert.deepEqual(imported(item, created, notCreated), { name: "IMG_1.JPG", ...want });
  });
}

importLeaves("made", { id: "p1" }, undefined, { state: "importing", photoId: "p1" });
importLeaves("already there", undefined, { type: "alreadyExists", existingId: "p0" }, { state: "exists", photoId: "p0" });
importLeaves("not a photo", undefined, { type: "invalidPhoto" }, { state: "unusable" });
importLeaves("refused otherwise", undefined, { type: "forbidden", description: "no" }, { state: "unsent", error: "no" });
importLeaves("no answer", undefined, undefined, { state: "unsent", error: "no answer" });

function photoLeaves(desc, photo, want) {
  test(`following: ${desc}`, () => {
    const item = { name: "IMG_1.JPG", state: "importing", photoId: "p1" };
    assert.deepEqual(followed(item, photo), { ...item, ...want });
  });
}

photoLeaves("still importing", { blobId: null, importJob: { blobId: "O1", error: null } }, {});
photoLeaves("finished",
  { blobId: "O1", importJob: null, renditions: { "h480.webp": { blobId: "R1" } } },
  { state: "done", thumb: "R1" });
photoLeaves("finished, without a thumbnail", { blobId: "O1", importJob: null, renditions: {} }, { state: "done", thumb: null });
photoLeaves("failed", { blobId: null, importJob: { blobId: "O1", error: "damaged" } }, { state: "failed", error: "damaged" });
photoLeaves("destroyed", null, { state: "failed", error: "the photo was destroyed" });

function leaving(desc, states, safe) {
  test(`leaving: ${desc}`, () => assert.equal(isSafeToLeave(states.map(state => ({ state }))), safe));
}

leaving("nothing dropped", [], true);
leaving("all handed over", [ "importing", "done", "exists", "unsent" ], true);
leaving("one waiting", [ "importing", "waiting" ], false);
leaving("one uploading", [ "done", "uploading" ], false);

function says(item, want) {
  test(`describe: ${item.state}`, () => assert.equal(describe(item), want));
}

says({ state: "waiting", size: 10 }, "waiting");
says({ state: "uploading", loaded: 1, total: 3 }, "uploading, 33%");
says({ state: "failed", error: "damaged" }, "failed to import: damaged");
test("describe: a large file says it would start over", () => {
  assert.match(describe({ state: "waiting", size: LARGE }), /starts over/);
});
