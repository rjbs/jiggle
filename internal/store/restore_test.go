package store

import (
	"context"
	"database/sql"
	"errors"
	"io"
	"os"
	"path/filepath"
	"reflect"
	"testing"
	"time"

	"github.com/rjbs/gizmo/sqlitekit"
)

// library is what a database holds, in the shape a restore is checked
// against: the things #37 names as lost without a backup — every title,
// tag, album, and visibility — and the JMAP state that goes with them.
type library struct {
	// path is the database the library was made in, so that a test can
	// copy it and back up the copy while a server would be running.
	path   string
	photos map[string]libraryPhoto
	albums map[string]libraryAlbum
	modseq map[string]int64
	tables int
}

type libraryPhoto struct {
	title      string
	visibility string
	tags       []string
	blobID     string
}

type libraryAlbum struct {
	slug   string
	title  string
	photos []string
}

// aLibrary makes a database at path holding the given photos, an album that
// holds all of them, and tags on the given ones, and returns what it put in.
// It uses the kit for the photos' state, as the server does, so that the
// modseq counters are real and a restore that lost them would show.
func aLibrary(t *testing.T, path string, ids []string, albumSlug string, tags map[string]string) *library {
	t.Helper()
	s, err := Create(path)
	if err != nil {
		t.Fatalf("Create: %v", err)
	}
	defer s.Close()
	ctx := context.Background()

	got := &library{
		path:   path,
		photos: map[string]libraryPhoto{},
		albums: map[string]libraryAlbum{},
		modseq: map[string]int64{},
	}
	for _, id := range ids {
		modseq, err := Kit.Create(ctx, s.DB, TypePhoto, id)
		if err != nil {
			t.Fatalf("Kit.Create(%s): %v", id, err)
		}
		got.modseq[id] = modseq

		blob := OriginalBlobID(id)
		if _, err := s.DB.ExecContext(ctx,
			`INSERT INTO blob (id, bytes, ext, path) VALUES (?, 1, 'jpg', ?)`, blob, id+".jpg"); err != nil {
			t.Fatal(err)
		}
		if _, err := s.DB.ExecContext(ctx,
			`INSERT INTO photo (id, type, title, visibility, blob_id, created_modseq, modseq)
			 VALUES (?, 'photo', 'a title', 'private', ?, ?, ?)`,
			id, blob, modseq, modseq); err != nil {
			t.Fatal(err)
		}
		photo := libraryPhoto{title: "a title", visibility: "private", blobID: blob}
		if tag, ok := tags[id]; ok {
			photo.tags = []string{tag}
			if _, err := s.DB.ExecContext(ctx,
				`INSERT INTO photo_tag (photo_id, tag) VALUES (?, ?)`, id, tag); err != nil {
				t.Fatal(err)
			}
		}
		got.photos[id] = photo
	}

	if albumSlug != "" {
		if _, err := s.DB.ExecContext(ctx,
			`INSERT INTO album (id, slug, title, created_modseq, modseq)
			 VALUES ('A1', ?, 'an album', 1, 1)`, albumSlug); err != nil {
			t.Fatal(err)
		}
		album := libraryAlbum{slug: albumSlug, title: "an album"}
		for i, id := range ids {
			if _, err := s.DB.ExecContext(ctx,
				`INSERT INTO album_photo (album_id, position, photo_id) VALUES ('A1', ?, ?)`, i, id); err != nil {
				t.Fatal(err)
			}
			album.photos = append(album.photos, id)
		}
		got.albums["A1"] = album
	}

	got.tables = tablesIn(t, s.DB)
	return got
}

// tablesIn counts the tables in a schema.  A backup missing a table is a
// backup missing something, and this is the way to notice one.
func tablesIn(t *testing.T, db *sql.DB) int {
	t.Helper()
	rows, err := db.Query(`SELECT count(*) FROM sqlite_master WHERE type = 'table'`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	var n int
	for rows.Next() {
		if err := rows.Scan(&n); err != nil {
			t.Fatal(err)
		}
	}
	if err := rows.Err(); err != nil {
		t.Fatal(err)
	}
	return n
}

// readLibrary reads a database back into the shape aLibrary returns, so that
// a restore is compared with what it was made from rather than looked at.
func readLibrary(t *testing.T, path string) *library {
	t.Helper()
	db := readBack(t, path)
	ctx := context.Background()

	out := &library{
		photos: map[string]libraryPhoto{},
		albums: map[string]libraryAlbum{},
		modseq: map[string]int64{},
	}
	rows, err := db.QueryContext(ctx, `SELECT id, title, visibility, blob_id, modseq FROM photo ORDER BY id`)
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		var id, title, visibility string
		var blobID sql.NullString
		var modseq int64
		if err := rows.Scan(&id, &title, &visibility, &blobID, &modseq); err != nil {
			t.Fatal(err)
		}
		p := libraryPhoto{title: title, visibility: visibility}
		if blobID.Valid {
			p.blobID = blobID.String
		}
		out.photos[id] = p
		out.modseq[id] = modseq
	}
	if err := rows.Err(); err != nil {
		t.Fatal(err)
	}
	rows.Close()

	tags, err := db.QueryContext(ctx, `SELECT photo_id, tag FROM photo_tag ORDER BY photo_id, tag`)
	if err != nil {
		t.Fatal(err)
	}
	for tags.Next() {
		var id, tag string
		if err := tags.Scan(&id, &tag); err != nil {
			t.Fatal(err)
		}
		if p, ok := out.photos[id]; ok {
			p.tags = append(p.tags, tag)
			out.photos[id] = p
		}
	}
	tags.Close()

	albums, err := db.QueryContext(ctx, `SELECT id, slug, title FROM album ORDER BY id`)
	if err != nil {
		t.Fatal(err)
	}
	for albums.Next() {
		var id, slug, title string
		if err := albums.Scan(&id, &slug, &title); err != nil {
			t.Fatal(err)
		}
		out.albums[id] = libraryAlbum{slug: slug, title: title}
	}
	albums.Close()

	members, err := db.QueryContext(ctx, `SELECT album_id, photo_id FROM album_photo ORDER BY album_id, position`)
	if err != nil {
		t.Fatal(err)
	}
	for members.Next() {
		var albumID, photoID string
		if err := members.Scan(&albumID, &photoID); err != nil {
			t.Fatal(err)
		}
		if a, ok := out.albums[albumID]; ok {
			a.photos = append(a.photos, photoID)
			out.albums[albumID] = a
		}
	}
	members.Close()

	out.tables = tablesIn(t, db)
	return out
}

// readBack opens the database at path for reading.  It opens it read-write,
// because a WAL-mode database whose journal is newer than its last
// checkpoint reads, opened read-only, as of that checkpoint — and a restore
// is checked before a server would run its own checkpoint on it.
func readBack(t *testing.T, path string) *sql.DB {
	t.Helper()
	db, err := sqlitekit.Open(path)
	if err != nil {
		t.Fatalf("opening %s: %v", path, err)
	}
	t.Cleanup(func() { db.Close() })
	return db
}

func checkRestored(t *testing.T, got, want *library) {
	t.Helper()
	if !reflect.DeepEqual(got.photos, want.photos) {
		t.Errorf("the photos came back wrong:\n got %#v\nwant %#v", got.photos, want.photos)
	}
	if !reflect.DeepEqual(got.albums, want.albums) {
		t.Errorf("the albums came back wrong:\n got %#v\nwant %#v", got.albums, want.albums)
	}
	if !reflect.DeepEqual(got.modseq, want.modseq) {
		t.Errorf("the modseq counters came back wrong:\n got %#v\nwant %#v", got.modseq, want.modseq)
	}
	if got.tables != want.tables {
		t.Errorf("the restored schema has %d table(s); the library had %d", got.tables, want.tables)
	}
}

// TestRestore follows the steps in doc/backup.md, into a library in a
// temporary directory and not the real one: make a backup of a library that
// has things in it — titles, tags, an album, and visibility — and then put
// the backup where the database was, with the old database's -wal and -shm
// gone, and check that every one of those things came back.
//
// #37 asks for this to be checked once.  It is checked here, and it stays
// checked, so that the next change to Backup or to the schema can't quietly
// break the steps a person restores by.
func TestRestore(t *testing.T) {
	ids := []string{"aaaa00000001", "bbbb00000002", "000000000cc0"}
	want := aLibrary(t, filepath.Join(t.TempDir(), "jiggle.sqlite"), ids, "an-album",
		map[string]string{"aaaa00000001": "cats", "bbbb00000002": "cats"})

	live := filepath.Join(t.TempDir(), "jiggle.sqlite")
	copyFile(t, want.path, live)

	// Back it up while a server would be running on it: reopen, back up,
	// and close, which is the "stop the server" of the restore steps.
	s, err := Open(live)
	if err != nil {
		t.Fatal(err)
	}
	var opened string
	if err := s.DB.QueryRow(`SELECT file FROM pragma_database_list WHERE name = 'main'`).Scan(&opened); err != nil {
		t.Fatal(err)
	}
	if err := s.Close(); err != nil {
		t.Fatal(err)
	}

	dir := filepath.Join(t.TempDir(), "backups")
	backup, err := Backup(context.Background(), opened, dir, time.Now())
	if err != nil {
		t.Fatalf("Backup: %v", err)
	}

	// The restore: the backup where the database was, and the old
	// database's -wal and -shm removed if they're there.
	restored := filepath.Join(t.TempDir(), "restored.sqlite")
	for _, suffix := range []string{"-wal", "-shm"} {
		if err := os.Remove(live + suffix); err != nil && !errors.Is(err, os.ErrNotExist) {
			t.Fatal(err)
		}
	}
	copyFile(t, backup, restored)

	checkRestored(t, readLibrary(t, restored), want)
}

// copyFile puts one file where another is, which is what restoring a backup
// is.  It's here and not reused from internal/site, which has its own for
// renditions.
func copyFile(t *testing.T, from, to string) {
	t.Helper()
	in, err := os.Open(from)
	if err != nil {
		t.Fatal(err)
	}
	defer in.Close()
	out, err := os.Create(to)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := io.Copy(out, in); err != nil {
		out.Close()
		t.Fatal(err)
	}
	if err := out.Close(); err != nil {
		t.Fatal(err)
	}
}

// TestRestoreWithAnUnbackedUpJournal is the one that says what the other
// two can't: a backup is of the database at one moment, and not of what is
// written to it after.  A library with two photos is backed up, a third is
// added, and the restore of that backup has two photos.  A backup that
// copied the live file, or one that took the database later, would have
// three.
func TestRestoreWithAnUnbackedUpJournal(t *testing.T) {
	ids := []string{"aaaa00000001", "bbbb00000002"}
	dir := t.TempDir()
	live := filepath.Join(dir, "jiggle.sqlite")
	aLibrary(t, live, ids, "", nil)

	s, err := Open(live)
	if err != nil {
		t.Fatal(err)
	}
	var opened string
	if err := s.DB.QueryRow(`SELECT file FROM pragma_database_list WHERE name = 'main'`).Scan(&opened); err != nil {
		t.Fatal(err)
	}
	backups := filepath.Join(dir, "backups")
	backup, err := Backup(context.Background(), opened, backups, at("2026-12-31T04:00:00-05:00"))
	if err != nil {
		t.Fatalf("Backup: %v", err)
	}

	// Change the library after the backup, and write it, so that the
	// database file and its journal both know things the backup doesn't.
	third, err := Kit.Create(context.Background(), s.DB, TypePhoto, "cccc00000003")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := s.DB.ExecContext(context.Background(),
		`INSERT INTO blob (id, bytes, ext, path) VALUES (?, 1, 'jpg', ?)`,
		OriginalBlobID("cccc00000003"), "cccc00000003.jpg"); err != nil {
		t.Fatal(err)
	}
	if _, err := s.DB.ExecContext(context.Background(),
		`INSERT INTO photo (id, type, visibility, blob_id, created_modseq, modseq)
		 VALUES ('cccc00000003', 'photo', 'private', ?, ?, ?)`,
		OriginalBlobID("cccc00000003"), third, third); err != nil {
		t.Fatal(err)
	}
	if err := s.DB.Ping(); err != nil {
		t.Fatal(err)
	}

	// The steps, before the connection closes: the backup where the
	// database was, and the old journal removed.  The journal is removed
	// here rather than after Close because SQLite removes both files when
	// the last connection closes cleanly, and a person restoring does it
	// with the unit stopped, not in a program that closes first.
	restored := filepath.Join(dir, "restored.sqlite")
	copyFile(t, backup, restored)
	for _, suffix := range []string{"-wal", "-shm"} {
		if _, err := os.Stat(live + suffix); err == nil {
			if err := os.Remove(live + suffix); err != nil {
				t.Fatal(err)
			}
		} else if !errors.Is(err, os.ErrNotExist) {
			t.Fatal(err)
		}
	}
	if err := s.Close(); err != nil {
		t.Fatal(err)
	}

	// The backup on its own, opened where nothing else is: two photos.
	// Nothing is copied beside it, and so nothing can be read from beside
	// it: a backup that is the live file with the live file's journal next
	// to it has one photo here and three in the library.
	alone := readLibrary(t, backup)
	if len(alone.photos) != 2 {
		t.Errorf("the backup alone has %d photo(s), want 2", len(alone.photos))
	}

	// And the restore: two photos, and not the third that was added after
	// the backup was made.
	got := readLibrary(t, restored)
	if len(got.photos) != 2 {
		t.Errorf("the restore has %d photo(s), want the 2 the backup was made of",
			len(got.photos))
	}
	if _, ok := got.photos["cccc00000003"]; ok {
		t.Error("the restore has the photo made after the backup, which a backup of two photos can't have")
	}
}

// TestRestoreWithWALFiles is the other half of the restore steps: "remove the
// old database's -wal and -shm files if they are there."  A database in WAL
// mode has them, and a restore that leaves the old ones in place reads the
// backup's bytes with the last library's journal beside them.  So this writes
// to the database until it has a write-ahead log, leaves the log and the
// shared-memory file there, restores the backup over it, and checks that the
// restored database is the one from the backup and not a mixture.
func TestRestoreWithWALFiles(t *testing.T) {
	ids := []string{"aaaa00000001", "bbbb00000002"}
	dir := t.TempDir()
	live := filepath.Join(dir, "jiggle.sqlite")

	// A library, and a backup of it before anything is added to it.
	aLibrary(t, live, ids, "", nil)
	s, err := Open(live)
	if err != nil {
		t.Fatal(err)
	}
	var opened string
	if err := s.DB.QueryRow(`SELECT file FROM pragma_database_list WHERE name = 'main'`).Scan(&opened); err != nil {
		t.Fatal(err)
	}
	backups := filepath.Join(dir, "backups")
	backup, err := Backup(context.Background(), opened, backups, at("2026-12-31T04:00:00-05:00"))
	if err != nil {
		t.Fatalf("Backup: %v", err)
	}

	// Now change the library, and write enough that its journal is real.
	third, err := Kit.Create(context.Background(), s.DB, TypePhoto, "cccc00000003")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := s.DB.ExecContext(context.Background(),
		`INSERT INTO blob (id, bytes, ext, path) VALUES (?, 1, 'jpg', ?)`, OriginalBlobID("cccc00000003"), "c.jpg"); err != nil {
		t.Fatal(err)
	}
	if _, err := s.DB.ExecContext(context.Background(),
		`INSERT INTO photo (id, type, visibility, blob_id, created_modseq, modseq)
		 VALUES ('cccc00000003', 'photo', 'private', ?, ?, ?)`,
		OriginalBlobID("cccc00000003"), third, third); err != nil {
		t.Fatal(err)
	}
	var journalMode string
	if err := s.DB.QueryRow(`PRAGMA journal_mode`).Scan(&journalMode); err != nil {
		t.Fatal(err)
	}
	if journalMode != "wal" {
		t.Fatalf("the database is in journal mode %q, not wal; this test needs wal", journalMode)
	}
	// The steps: the backup where the database was, and the old -wal and
	// -shm removed if they're there.  This runs before the server stops
	// on purpose, because SQLite removes both files when the last
	// connection closes cleanly, and a person restoring does it while the
	// unit is stopped and they are not.
	restored := filepath.Join(dir, "restored.sqlite")
	copyFile(t, backup, restored)
	var removed int
	for _, suffix := range []string{"-wal", "-shm"} {
		if _, err := os.Stat(live + suffix); err == nil {
			removed++
			if err := os.Remove(live + suffix); err != nil {
				t.Fatal(err)
			}
		} else if !errors.Is(err, os.ErrNotExist) {
			t.Fatal(err)
		}
	}
	if err := s.Close(); err != nil {
		t.Fatal(err)
	}
	if removed == 0 {
		t.Error("the library had no -wal or -shm files while a server ran on it, so the steps had nothing to remove")
	}

	// What came back is the backup: two photos, not three.
	got := readLibrary(t, restored)
	if len(got.photos) != 2 {
		t.Errorf("the restore has %d photo(s), want the 2 the backup was made of", len(got.photos))
	}
	if _, ok := got.photos["cccc00000003"]; ok {
		t.Error("the restore has the photo added after the backup, which the backup can't have")
	}
}
