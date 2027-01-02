# Working on Jiggle

`README.md` says what Jiggle is, `PLAN.md` is the design and the reasons
for it, and `doc/` describes what's built: start with `doc/library.md` and
`doc/types.md`.  When a decision in `PLAN.md` changes, change it there.

## Writing

Everything written for Jiggle's site, and the documents in `doc/`, follows
imprint's style guide, which every Semiotic Systems site shares:

@../semiotic-imprint/STYLE.md

Jiggle is two Go programs, `jiggle` and `jig`, below.  It was a Perl
program first, which kept a library as TOML files; that was deleted on
2026-11-23, and is in the history before the commit "Delete Perl jiggle".
Comments that say something is done "as Perl jiggle did" explain why the
site's bytes are what they are: a page that comes out differently is
uploaded again.

## Where work is tracked

- **Major work is GitHub issues** on rjbs/jiggle.  #20 was the move from
  the Perl program to a JMAP server in Go, with its parts as sub-issues
  (#21–#28).  It's done, and closed.
- **Small deferred things are Loose Threads** (`lt`).  When a thread grows
  into major work, or an issue covers it, close the thread with a note
  pointing at the issue.
- **This repository is public.**  Keep private details out of issues,
  commits and this file: hostnames, NAS paths, the real private zones.

## Committing

- Each change is built on a topic branch, named for it, as a series of
  commits, and merged into `main` with `git merge --no-ff`, keeping the
  default "Merge branch 'NAME'" message.  So `main` is a series of
  merges, each subtending the commits that made one change.  Push the
  branch as work goes, and `main` once it's merged.  Never force-push or
  rewrite published history without asking.
- Run `make test` and check *its* exit status before committing.  Never
  pipe it into `tail` in an `&&` chain: the pipeline's status is `tail`'s,
  so failing tests would commit, and then publish.
- Tests that need vips, ffmpeg, exiftool or node skip without them, so a
  pass doesn't prove the tools work; run `go test -v` and read the skips.
  The test that drives the editor in a browser runs only with
  `JIGGLE_PLAYWRIGHT` set to a directory where Playwright is installed.
- The editor and the uploader are JavaScript, in `share/editor` and
  `share/upload`, with no build step.  Their tests are run by `go test`,
  from `internal/server/testdata`.

## The schema

`internal/store/store.go` has the schema as a list of migrations.  There
is a real database now, so **never edit a migration that exists; append
one.**

## Two programs

`jiggle` is the server and the tools that need the library; `jig` is the
JMAP client, and nothing else (#35).  They're divided by who runs them:
the one runs on the library's host, the other anywhere the photos are.

`cmd/jig/jig_test.go` says so, and fails if a client command reaches into
`internal/store` or pulls in `internal/derive`, which is what runs vips.
Adding a command to `jig` means adding a file in `cmd/jig` and an entry in
its `commands` map; if it needs the library, it belongs in `jiggle`
instead.

## What it needs

`README.md` lists the programs.  Two things that have gone wrong:

- vips must be 8.15 or newer: renditions are written with `keep=none`.
  Debian 12's 8.14 fails on every image.
- Without `libheif-plugin-libde265`, vips lists HEIF support but can't
  decode HEIC, so iPhone photos fail while JPEGs work.  No test covers this
  yet; check by making a thumbnail of a real HEIC.

Pagefind runs as `npx pagefind@VERSION` (pinned in
`internal/site/search.go`), which needs Node.  A `pagefind` on `PATH` is
used instead, whatever its version.

## The real library

It isn't in this repository; ask where it is.

- **Treat it as read-only** unless asked to change it.  To try something,
  make a library in a temporary directory, as the tests do.
- **Never stop a server by name**, as with `pkill jiggle`: the real one
  may be running.  Stop the one you started, by its process id.  The
  real one is the `jiggle` systemd service (`doc/server.md`).
- **The `jiggle` user owns it**, and anything that writes to it runs as
  that user, by `sudo -u jiggle`: a build run as anyone else copies every
  rendition instead of hardlinking it.
- Only one machine syncs the site to Bunny, and the record of what it
  uploaded can't be made again; see `doc/publishing.md`.

## Gizmo

The JMAP machinery is `github.com/rjbs/gizmo`, shared with the user's
other Go JMAP servers.  Ask where they're checked out.
