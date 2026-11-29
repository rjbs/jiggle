// What the uploader knows, apart from the page: which files to take, where
// each one is on its way into the library, and how that's said.  It's
// tested by internal/server/testdata/upload.test.mjs.  -- claude, 2026-11-29

// A file larger than this is warned about: an upload can't be resumed, so
// one interrupted partway is lost and has to be sent again whole.
export const LARGE = 1 << 30;

// takeFromFolder picks, from the names of what's in a dropped folder, the
// files to upload: those whose names don't begin with a dot.  What's in
// its folders is left alone, as ingest leaves it.  Each entry is
// { name, isFile }, as a FileSystemEntry has.
export function takeFromFolder(entries) {
  return entries.filter(e => e.isFile && !e.name.startsWith("."));
}

// modifiedAt gives a file's modification time, in milliseconds since the
// epoch, as Photo/import's modified wants it: the time on the browser's
// clock, with its UTC offset, like 2026-07-17T17:23:17-04:00.
// offsetMinutes is as Date's getTimezoneOffset gives it: minutes behind
// UTC, so positive west of Greenwich.
export function modifiedAt(ms, offsetMinutes) {
  const local = new Date(ms - offsetMinutes * 60_000);
  const stamp = local.toISOString().slice(0, 19);
  if (offsetMinutes === 0) return `${stamp}Z`;
  const ahead = -offsetMinutes;
  const abs = Math.abs(ahead);
  const pad = (n) => String(n).padStart(2, "0");
  return `${stamp}${ahead < 0 ? "-" : "+"}${pad(Math.floor(abs / 60))}:${pad(abs % 60)}`;
}

// An item is one file on its way in.  Its state is one of these, and the
// ones marked final are where it stays.
//
//   waiting      to be uploaded
//   uploading    being uploaded; loaded and total say how far
//   importing    uploaded, and Photo/import has made the photo, whose
//                renditions the server is making
//   done         the photo has its original and renditions          final
//   exists       already a photo's original, or being imported      final
//   unusable     not a photo or a video of a kind Jiggle can use     final
//   failed       the server couldn't import it; error says why       final
//   unsent       couldn't be uploaded, or Photo/import refused it    final
//                for another reason; error says why
//   tooLarge     larger than the server takes                        final
export const FINAL = new Set([ "done", "exists", "unusable", "failed", "unsent", "tooLarge" ]);

// isSafeToLeave reports whether the page can be closed without losing
// anything: whether every item has been handed to the server, which goes
// on without the page.
export function isSafeToLeave(items) {
  return items.every(i => i.state === "importing" || FINAL.has(i.state));
}

// imported gives the item's next state from what Photo/import said of it:
// a created photo, or a SetError.
export function imported(item, created, notCreated) {
  if (created) return { ...item, state: "importing", photoId: created.id };
  switch (notCreated?.type) {
    case "alreadyExists": return { ...item, state: "exists", photoId: notCreated.existingId };
    case "invalidPhoto":  return { ...item, state: "unusable" };
    default:
      return { ...item, state: "unsent", error: notCreated?.description || notCreated?.type || "no answer" };
  }
}

// followed gives the item's next state from the photo as the server now
// has it, with its blobId, importJob and renditions.  A photo that isn't
// there any more was given up by someone else, and that's a failure here.
export function followed(item, photo) {
  if (!photo) return { ...item, state: "failed", error: "the photo was destroyed" };
  if (photo.importJob?.error) return { ...item, state: "failed", error: photo.importJob.error };
  if (!photo.importJob && photo.blobId) {
    return { ...item, state: "done", thumb: photo.renditions?.["h480.webp"]?.blobId ?? null };
  }
  return item;
}

// describe says where an item is, in a few words.
export function describe(item) {
  switch (item.state) {
    case "waiting":   return `waiting${large(item)}`;
    case "uploading": return `uploading, ${percent(item.loaded, item.total)}${large(item)}`;
    case "importing": return "importing";
    case "done":      return "imported";
    case "exists":    return "already in the library";
    case "unusable":  return "not a photo or video Jiggle can use";
    case "failed":    return `failed to import: ${item.error}`;
    case "unsent":    return `not sent: ${item.error}`;
    case "tooLarge":  return "too large to upload";
  }
  return item.state;
}

function large(item) {
  return item.size >= LARGE ? " (large: if interrupted, it starts over)" : "";
}

function percent(loaded, total) {
  if (!total) return "0%";
  return `${Math.floor(100 * loaded / total)}%`;
}

// tally counts the items in each state, for the page's summary.
export function tally(items) {
  const out = {};
  for (const i of items) out[i.state] = (out[i.state] ?? 0) + 1;
  return out;
}
