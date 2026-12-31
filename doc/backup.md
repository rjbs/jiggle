# Backing up a library

A library served by `jiggle serve` is two things that can't be made
again: the database, and the originals.

Run `backup` as the user that owns the library; see
[server.md](server.md).

## The database

    jiggle backup --db jiggle.sqlite --to DIR [--keep N]

writes `DIR/jiggle-YYYYMMDDTHHMMSSZ.sqlite`, named for the time in UTC, and
prints its path.  It's safe while the server is running, and the backup is
the database as it was at one moment.  Copying the live file is not safe: a
database in use is the file, its write-ahead log beside it, and whatever is
half written to either.

A backup is one file, a whole SQLite database, and it has been checked for
corruption before it gets its name.  A backup that fails leaves nothing
behind but, at worst, a file whose name ends in `.partial`.

With `--keep N`, all but the newest N backups in the directory are then
removed.  Only files named as backups are counted or removed.

There is no history of changes and no undo (#23), so the backups are the
only way back from a mistake, to the time of the last one.  On the host
that runs the library, `deploy/jiggle-backup.service` and
`deploy/jiggle-backup.timer` run it on a timer, as the `jiggle` user, and
keep seven; see "On a timer" below.  Where it is run by hand or from cron,
run it as often as that should be, and keep enough of them to notice a
mistake in time.

An original that nothing uses is removed after 30 days, if `jiggle expire
--really` is run; see [library.md](library.md).  So a backup of the database
more than 30 days old may have photos whose originals are only in the backup
of the originals, if that keeps files that are gone from the library.

To restore, stop the server (`systemctl stop jiggle`), put the backup where the database was, and
remove the old database's `-wal` and `-shm` files if they are there.

## On a timer

`deploy/jiggle-backup.service` is a oneshot unit that runs the command
above, and `deploy/jiggle-backup.timer` starts it daily at 04:00 local.
Install them beside the server's own unit:

    sudo install -m 644 deploy/jiggle-backup.{service,timer} /etc/systemd/system/
    sudo systemctl daemon-reload
    sudo systemctl enable --now jiggle-backup.timer

    systemctl list-timers jiggle-backup.timer   # when the next one is
    systemctl start jiggle-backup.service       # and now, once
    journalctl -u jiggle-backup.service         # what it did

It runs as `jiggle`, which owns the library, for the reason `doc/server.md`
gives: reading a database in WAL mode means writing its `-shm` file.  Its
`ReadWritePaths` names the library, and the backups go inside it, so that
`ProtectSystem=strict` doesn't leave the unit nowhere to write.

It has no network and no writable `/tmp`.  A backup reads one file and
writes another.

A timer rather than a cron entry: the unit is started by systemd's clock,
so a backup missed while the host was off is made when it comes back
(`Persistent=yes`), rather than at whatever hour cron happened to reach.
The timer's interval and the service's `--keep` are one decision between
them, and both numbers are in those two files.

## The originals

Everything under `originals/` in the library.  The files never change once
they're there, so any tool that copies new files will do.  A file under
`originals/incoming/` is an upload still arriving, and needn't be kept.

Back the database up first.  A backup of the database that knows of an
original the other backup hasn't got is a photo that can't be restored; the
other way around is only an unused file.

Nothing in `deploy/` copies them.  A `rsync` of `originals/` to somewhere
off the machine is what does it, and this says so rather than leaving it to
be worked out: the units here are for the database, and the originals are a
copying problem with their own answer.  An `rsync --ignore-existing` is the
shape of it, since it copies new files and never overwrites, which is what
the originals never need.

## What needn't be backed up

Renditions can be made again from the originals, and the site can be built
again from the database and the renditions.  Both take long enough that
copies are worth having, but nothing is lost with them.
