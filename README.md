# Jiggle

Jiggle keeps a library of photos and short videos, and publishes it as a
static web site.  It was written to replace Flickr.

It is two programs, written in Go, divided by who runs them (#35):

**`jiggle`**, which needs the library, and so runs on the library's host:

- **`serve`** serves the library over JMAP, and serves an editor, which is
  a web page and a JMAP client like any other.  The library is a SQLite
  database and a directory of files.  It runs as a service, under systemd.
- **`build`** builds the site: a page for each photo, albums, tags, an
  archive by date, a map, search, and a feed.
- **`sync`** publishes the built site, to a Bunny storage zone or to a web
  server by rsync, sending only what changed.
- **`backup`** makes a safe copy of the database.
- **`expire`** removes files that no photo has used for 30 days.
- **`fsck`** checks the library's files against the database.
- **`init`** makes an empty database.

**`jig`**, which is a JMAP client and nothing else, so runs anywhere the
photos are, as whoever is adding them:

- **`ingest`** adds photos, by uploading them to the server.

A test in `cmd/jig` says so: the client's packages are checked against the
server's, so a new command of it can't quietly reach into the database or
pull in the programs an import needs.  It's about a tenth the size of
`jiggle`, which is mostly the tailnet.

`jiggle COMMAND -h` and `jig COMMAND -h` list a command's options.

    make install    # builds jiggle into ~/bin
    make client     # builds jig into ~/bin
    make deploy     # installs jiggle as the service, on the library's host
    make test

## Documentation

- [PLAN.md](PLAN.md): the design, and the reasons for it
- [doc/library.md](doc/library.md): what a library is on disk
- [doc/types.md](doc/types.md): the JMAP types and methods, Photo and Album
- [doc/server.md](doc/server.md): running the server, and as a service
- [doc/ingest.md](doc/ingest.md): adding photos, with `jig`
- [doc/publishing.md](doc/publishing.md): building and syncing the site
- [doc/backup.md](doc/backup.md): backing up, and restoring
- [apple/README.md](apple/README.md): the app for iOS and macOS

## What it needs

- **Go**, of the version `go.mod` names.  With `GOTOOLCHAIN=auto`, which
  is the default, an older `go` downloads it.
- **libvips** 8.15 or newer (`vips` and `vipsheader`), to make images.
- **ffmpeg** (and `ffprobe`), to encode video and take its poster.
- **exiftool**, to read what a file is and what it says of itself.
- **Node**, for `build` to make the search index with Pagefind, by `npx`.
  `build --no-search` does without.

On Debian 13:

    apt install libvips-tools libheif-plugin-libde265 ffmpeg libimage-exiftool-perl

Without `libheif-plugin-libde265`, vips says it supports HEIF and can't
decode HEIC, so photos from an iPhone fail while JPEGs work.

## History

Jiggle was first a Perl program that kept a library as TOML files, one for
each photo, and built the site on a laptop.  The one library there was
moved to the database on 2026-11-23, and the Perl program and the tool
that moved the library were then deleted.  They are in this repository's
history, before the commit "Delete Perl jiggle".  Until then the Go
program was called `jiggle-go`.
