# A library

A library is a database and a directory.

    jiggle.sqlite            the database: every photo and album, and settings
    LIBRARY/
      originals/AB/DIGEST.EXT    the photos and videos, exactly as they came
      renditions/AB/DIGEST.EXT   the images and video made from them

The database is given to each command as `--db`, and the directory as
`--library`.  The database needn't be inside the directory.

A new library begins with an empty database, made by

    jiggle init --db FILE

and an empty directory, which `serve` fills.  `init` won't touch a file
that's already there.

## Files

Every file is a **blob**, with a row in the database's `blob` table that
gives its path, relative to the library.  A blob's id is a letter and the
SHA-256 of its bytes: `O` for an original, which an upload is from the
moment it arrives, and `R` for a rendition.  `AB` in a path is the first
two digits of that digest.

- **Originals are never modified**, and are kept read-only.  An original
  replaced by a better file is kept until it expires.
- **Renditions are never overwritten.**  One made again with the same
  bytes is the same blob; with different bytes, it's a new one beside the
  old.
- **Nothing records where the library is.**  A library can be moved or
  renamed.  A built site shares its pictures with the library by
  hardlinks, so move the two together with `mv` or `rsync -aH`.
- `originals/incoming/` and `renditions/making/` hold files while they
  arrive or are made.  A server removes what's in them as it starts, and
  holds a lock on `serve.lock` while it runs.
- The library is owned by the user the server runs as, and whatever else
  writes to it must run as that user; see [server.md](server.md).

## Expiring blobs

A blob falls out of use when its photo is destroyed, when an original is
replaced, when renditions are made again, or when an upload never becomes a
photo.  It stays in the library until `expire` removes it:

    jiggle expire --db FILE --library DIR [--really]

lists the blobs that nothing has used for 30 days, and how much space they
take.  With `--really`, it removes them.

- **It can't be undone**, so the 30 days are for noticing a mistake.  An
  original is safe for 30 days from when its photo was destroyed, however
  old the photo is.  To get the photo back, see [backup.md](backup.md).
- **It's safe while the server is running.**  Run it as the user that owns
  the library, as often as you like; nothing runs it for you.
- **Sending a file again** starts its 30 days again.
- **A blob whose file is missing** is reported and left alone, in case the
  directory given isn't the right library.
- **Removing a rendition frees no space** while a built site still has a
  hardlink to it.  The next build removes that.

Blobs that were already unused when the database learned to keep track, in
December 2026, count their 30 days from then.

## Checking a library

    jiggle fsck --db FILE --library DIR [--verify]

checks the files against the database.  It changes nothing, and it's safe
while the server is running.  It reports these faults, and fails if there
are any:

| Fault | |
|---|---|
| `database` | SQLite finds the database corrupt. |
| `missing` | A blob has no file. |
| `damaged` | A blob's file is the wrong size, or can't be read.  With `--verify`, also one whose bytes have changed. |
| `no record` | A file is no blob's.  A server stopped suddenly can leave one behind, and nothing uses it. |

It also lists photos that could use a look, which aren't faults: those with
`no original`, because their first import failed, and those with `no date`.

`--verify` reads every file and checks it against its digest, which finds a
bad disk or a bad copy.  It takes as long as reading the whole library.

A file with no record isn't reported until it's an hour old, because the
server puts a file in place just before recording it.  `fsck` doesn't
report blobs that nothing uses; `expire` lists those.

## Finding renditions to make again

    jiggle stale --db FILE [--really]

says which of the library's renditions are not what the recipes would make of
them now, and which a recipe asks for and no photo has.  It changes nothing
unless `--really` is given, and it's safe while the server is running.

A rendition is reported for one of these reasons:

| Reason | |
|---|---|
| `recipe changed` | It was made by an older version of a recipe that still makes it. |
| `original changed` | It was made from an original the photo is no longer shown by. |
| `rotation changed` | It was made before the photo's rotate changed. |
| `missing` | A recipe asks for it and the photo does not have one. |
| `no recipe makes it` | No recipe makes that name any more. |

Each photo's rendition records the original, the recipe version and the turn
it was made from, which is what makes this possible; nothing looked at them
until now.  Checking that a file's bytes still match its digest is `fsck`'s
job, not this one's.

`--really` asks for each reported photo's renditions to be made again, by
setting its `importBlobId` to the blob its own original already is — which is
how a remake is asked for elsewhere.  The new set is made beside the old one
and switched to in one transaction, so the site goes on publishing the old set
until then.  A photo whose import is already under way, or one with no
original, is left alone and counted.

## Getting it out

    jiggle export --db FILE --out DIR

writes everything the database knows as a tree of TOML files: `jiggle.toml`
for the site's own settings, `photos/<id>.toml` for each photo, and
`albums/<slug>.toml` for each album.  That is the shape Perl jiggle's library
had, and it is what a person or another program can read without jiggle or
SQLite.

It changes nothing in the database, and is safe while the server runs.  A file
is written only when its bytes differ, so running it twice changes nothing and
the tree can be kept in git; photos come out in order of id and albums in order
of slug, so the same database always exports to the same bytes.

A key a photo hasn't got is not written at all — no empty `taken`, no
`rotate = 0` — so a file says only what is known.  Files already in the
directory that the export doesn't have are left alone: the tree is written
into, not made fresh, because a library may have files in it the database never
heard of.

## What can't be made again

The database and `originals/`.  See [backup.md](backup.md).  Renditions
can be made again from the originals, though nothing does that for a whole
library yet (#30).

If the site is synced to Bunny, the record of what was uploaded can't be
made again either, short of uploading the whole site; see
[publishing.md](publishing.md).

## Settings

The database's `setting` table holds the site's settings, one row each:

| Setting | |
|---|---|
| `title` | The site's title. |
| `base_url` | Where the site is published, like `https://photos.example.com`. |
| `author` | Who the feed says the photos are by. |
| `location_precision` | How many decimal places of a location are published. |
| `publish.…` | Where the site is synced to; see [publishing.md](publishing.md). |

The `private_zone` table holds circles, each a `lat`, a `lon` and a
`radius` in meters.  A photo taken inside one is published with no
location.

No command changes a setting.  Settings are changed with `sqlite3`.

## A library that began with Perl Jiggle

Jiggle once kept a library as files alone, and the one library that was
moved to a database still has that layout around it:

- **Its originals and renditions are where they were**, at
  `originals/AB/ID.EXT` and under `derived/`, and the `blob` table has
  those paths.  So `derived/` is not a cache to be cleared: it holds the
  renditions of every photo that hasn't had them made again.
- **A photo's id** was the first twelve hex digits of its original's
  digest.  New photos get twelve random hex digits.
- `jiggle.toml` and `meta/`, which held what the database holds now, are
  read by nothing.
- `.jiggle/` held Perl's caches.  Nothing reads them, except
  `bunny-uploaded.json`, if `sync` is told to keep its record there.
