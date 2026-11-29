# Running the server

    jiggle serve --db FILE --library DIR [--listen ADDR]
                 [--tailnet NAME --tailnet-state DIR --allow LOGIN...]

`serve` serves a library over JMAP (see [types.md](types.md)), and
serves three pages:

- `/` says how the library stands: how many photos there are of each
  visibility, what's pending, what failed to import, what's importing, and
  the server's version and the programs it uses.  It links to the editor.
- `/editor/` is the editor, a JMAP client like any other (see `PLAN.md`).
  `/?q=…`, where it used to be, is sent there.
- `/upload/` is the uploader: photos and videos dropped on it, or folders
  of them, are uploaded and imported, pending, as by `ingest`, and it shows
  how each is getting on.  Once a file's import has begun, the page can be
  closed and the server finishes it.

## Where it listens

- **`--listen`**, `localhost:8739` unless told otherwise, is plain HTTP
  with no authentication, for things on the same host.  `--listen ''`
  turns it off.
- **`--tailnet NAME`** joins the tailnet as a node of that name, and
  serves HTTPS there, at `https://NAME.TAILNET.ts.net/`, to the logins
  given by `--allow`, like `someone@github`, and no one else.  The node's
  state is kept in `--tailnet-state`, which must never be copied to
  another machine.  The first time, the server logs a URL to visit to
  authorize the node; then turn off key expiry for the node in the
  tailnet's admin console.

Either way, the server refuses requests that a page from another site has a
browser make, and requests addressed to a name that isn't its own.

`ingest`, run on another machine on the tailnet, is told where the server
is by `--url` or `JIGGLE_URL`.

## Starting and stopping

Before it serves, the server:

- checks that it has the programs it needs, and logs their versions and
  its own.  Without one of them, or with a vips older than 8.15, it
  won't start.
- takes a lock on the library (`serve.lock`, in it).  A second server of
  the same library won't start.
- removes whatever a server that stopped suddenly left in
  `originals/incoming/` and `renditions/making/`.

On SIGTERM or an interrupt, it stops listening, gives the requests underway
ten seconds, and stops the imports underway.  Those aren't failed: the next
server begins them again, keeping the renditions they had made.  An upload
cut off is lost, and the next `ingest` sends it again.

## As a service

`deploy/jiggle.service` runs the server under systemd, as the `jiggle`
user, with the library at `/srv/jiggle`, on localhost and on the tailnet
as `jiggle`.  The file says how to install it.  `make deploy` runs the
tests, builds Jiggle, installs it as `/usr/local/bin/jiggle`, and restarts
the service.

**The `jiggle` user owns the whole library**, and everything that writes
to it must run as that user: `build`, `sync`, `backup`, and `sqlite3` when
changing a setting.  Anyone can read the library, but:

- `build` hardlinks renditions into the site, and where
  `fs.protected_hardlinks` is set (as it is by default on Debian), only a
  file's owner can make a link to a file it can't write.  A build run as
  anyone else copies every rendition instead, which doubles the space they
  take and makes rsync upload all of them again.  The build warns when
  it copies.
- reading a database in WAL mode means writing its `-shm` file.

So, for example:

    sudo -u jiggle jiggle backup --db /srv/jiggle/jiggle.sqlite --to DIR

Running these from systemd instead is #34.

### Setting it up

Once, on the host:

    sudo adduser --system --group --home /var/lib/jiggle --no-create-home jiggle
    sudo chown -R jiggle:jiggle LIBRARY
    sudo ln -s LIBRARY /srv/jiggle

`chown` doesn't break hardlinks, so a built site kept inside the library
stays linked to the renditions, and the originals stay read-only.  The
user's home is the unit's state directory, which systemd makes.

Then install the unit as its file says, and `make deploy`.
