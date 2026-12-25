package store

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"testing"
	"time"

	"github.com/rjbs/gizmo/sqlitekit"
)

const longAgo = "2020-01-01T00:00:00Z"

// expiryStore is a store, and the library beside it, with blobs named by
// their ids, all last used long ago:
//
//	O1, R1, R2   photo p1's original, rendition, and a rendition its import
//	             has made
//	O2           what p1 is importing
//	O3           what p1's rendition was made from
//	O4, R4       nothing's
func expiryStore(t *testing.T) (*Store, string) {
	t.Helper()
	s, library := newStore(t), t.TempDir()
	for _, id := range []string{"O1", "O2", "O3", "O4", "R1", "R2", "R4"} {
		if err := os.WriteFile(filepath.Join(library, id), []byte(id), 0o444); err != nil {
			t.Fatal(err)
		}
		run(t, s, `INSERT INTO blob (id, bytes, ext, path) VALUES (?1, 2, '', ?1)`, id)
	}
	run(t, s, `INSERT INTO photo (id, type, visibility, blob_id, import_blob_id, created_modseq, modseq)
		VALUES ('p1', 'photo', 'public', 'O1', 'O2', 1, 1)`)
	run(t, s, `INSERT INTO photo_rendition  VALUES ('p1', 'a', 'R1', 'O3', '1', 0, 1, 1)`)
	run(t, s, `INSERT INTO import_rendition VALUES ('p1', 'a', 'R2', 'O2', '1', 0, 1, 1)`)
	run(t, s, `UPDATE blob SET last_used = ?`, longAgo)
	return s, library
}

func run(t *testing.T, s *Store, query string, args ...any) {
	t.Helper()
	if _, err := s.DB.Exec(query, args...); err != nil {
		t.Fatalf("%s: %v", query, err)
	}
}

func column(t *testing.T, s *Store, query string, args ...any) []string {
	t.Helper()
	rows, err := s.DB.Query(query, args...)
	if err != nil {
		t.Fatalf("%s: %v", query, err)
	}
	defer rows.Close()
	got := []string{}
	for rows.Next() {
		var v string
		if err := rows.Scan(&v); err != nil {
			t.Fatal(err)
		}
		got = append(got, v)
	}
	if err := rows.Err(); err != nil {
		t.Fatal(err)
	}
	return got
}

// A column that refers to blobs, and that expiry doesn't know of, would
// have blobs that are in use counted as unused.  A new one needs triggers,
// too: see the migration that adds blob.last_used.
func TestBlobReferences(t *testing.T) {
	want := column(t, newStore(t), `
		SELECT m.name || '.' || f."from" FROM sqlite_master m, pragma_foreign_key_list(m.name) f
		WHERE m.type = 'table' AND f."table" = 'blob' ORDER BY 1`)
	var got []string
	for _, ref := range blobReferences {
		got = append(got, ref[0]+"."+ref[1])
	}
	slices.Sort(got)
	if !reflect.DeepEqual(got, want) {
		t.Errorf("blobReferences is %v, and the schema's are %v", got, want)
	}
}

// letsGo checks which blobs a statement marks as just used.
func letsGo(t *testing.T, statement string, want ...string) {
	t.Helper()
	s, _ := expiryStore(t)
	run(t, s, statement)
	got := column(t, s, `SELECT id FROM blob WHERE last_used > ? ORDER BY id`, longAgo)
	if !slices.Equal(got, want) {
		t.Errorf("%s: let go of %v, want %v", statement, got, want)
	}
}

func TestLastUsed(t *testing.T) {
	letsGo(t, `DELETE FROM photo`, "O1", "O2", "O3", "R1", "R2")
	letsGo(t, `UPDATE photo SET blob_id = 'O4'`, "O1", "O2")
	letsGo(t, `UPDATE photo SET import_blob_id = NULL`, "O1", "O2")
	letsGo(t, `UPDATE photo SET title = 'x'`)
	letsGo(t, `DELETE FROM photo_rendition`, "O3", "R1")
	letsGo(t, `UPDATE photo_rendition SET blob_id = 'R4'`, "O3", "R1")
	letsGo(t, `UPDATE photo_rendition SET original = 'O1'`, "O3", "R1")
	letsGo(t, `DELETE FROM import_rendition`, "O2", "R2")
	letsGo(t, `UPDATE import_rendition SET blob_id = 'R4'`, "O2", "R2")
	letsGo(t, `UPDATE import_rendition SET original = 'O1'`, "O2", "R2")
	letsGo(t, `INSERT INTO blob (id, bytes, ext, path) VALUES ('O5', 1, '', 'O5')`, "O5")
}

// expires runs a statement, tries to expire every blob not used since the
// time given, and checks which went, from the database and the library
// alike.
func expires(t *testing.T, statement string, since time.Time, want ...string) {
	t.Helper()
	ctx := context.Background()
	s, library := expiryStore(t)
	run(t, s, statement)
	all := column(t, s, `SELECT id FROM blob ORDER BY id`)

	var got []string
	for _, id := range all {
		removed, err := s.ExpireBlob(ctx, library, id, since)
		if err != nil {
			t.Errorf("%s: expiring %s: %v", statement, id, err)
		}
		if removed {
			got = append(got, id)
		}
		_, err = os.Stat(filepath.Join(library, id))
		inLibrary := err == nil
		inDatabase := len(column(t, s, `SELECT id FROM blob WHERE id = ?`, id)) == 1
		if inLibrary == removed || inDatabase == removed {
			t.Errorf("%s: %s removed: %v; in the library: %v; in the database: %v", statement, id, removed, inLibrary, inDatabase)
		}
	}
	if !slices.Equal(got, want) {
		t.Errorf("%s: expired %v, want %v", statement, got, want)
	}
}

func TestExpireBlob(t *testing.T) {
	nothing := `SELECT 1`
	recently := time.Now().Add(-time.Hour)
	then, _ := time.Parse(blobTime, longAgo)

	expires(t, nothing, recently, "O4", "R4")
	expires(t, nothing, then, "O4", "R4")
	expires(t, nothing, then.Add(-time.Second))
	expires(t, `UPDATE photo SET blob_id = 'O4'`, recently, "R4")
	expires(t, `DELETE FROM photo`, recently, "O4", "R4")
	expires(t, `DELETE FROM photo`, time.Now().Add(time.Hour), "O1", "O2", "O3", "O4", "R1", "R2", "R4")
}

func TestUnusedBlobs(t *testing.T) {
	s, _ := expiryStore(t)
	run(t, s, `UPDATE blob SET last_used = '2021-01-01T00:00:00Z' WHERE id = 'O4'`)
	got, err := s.UnusedBlobs(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	want := []UnusedBlob{
		{ID: "R4", Path: "R4", Bytes: 2, LastUsed: time.Date(2020, 1, 1, 0, 0, 0, 0, time.UTC)},
		{ID: "O4", Path: "O4", Bytes: 2, LastUsed: time.Date(2021, 1, 1, 0, 0, 0, 0, time.UTC)},
	}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("got %v, want %v", got, want)
	}
}

// expiryFails checks that a blob that nothing uses, with the given path, is
// kept, and why.
func expiryFails(t *testing.T, path string, want error) {
	t.Helper()
	s, library := expiryStore(t)
	run(t, s, `UPDATE blob SET path = ? WHERE id = 'O4'`, path)
	removed, err := s.ExpireBlob(context.Background(), library, "O4", time.Now())
	if removed || err == nil || want != nil && !errors.Is(err, want) {
		t.Errorf("expiring %s: removed %v, with error %v", path, removed, err)
	}
	if len(column(t, s, `SELECT id FROM blob WHERE id = 'O4'`)) != 1 {
		t.Errorf("expiring %s: its row is gone", path)
	}
}

func TestExpireBlobFails(t *testing.T) {
	expiryFails(t, "missing", ErrBlobFileMissing)
	expiryFails(t, "../elsewhere", nil)
}

// A database from before last_used was kept starts every blob's time when
// it's brought up to date.
func TestLastUsedMigration(t *testing.T) {
	path := filepath.Join(t.TempDir(), "jiggle.sqlite")
	db, err := sqlitekit.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := sqlitekit.Migrate(context.Background(), db, migrations[:1]); err != nil {
		t.Fatal(err)
	}
	if _, err := db.Exec(`INSERT INTO blob (id, bytes, ext, path) VALUES ('O1', 1, '', 'O1')`); err != nil {
		t.Fatal(err)
	}
	db.Close()

	before := time.Now().Truncate(time.Second)
	s, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	blobs, err := s.UnusedBlobs(context.Background())
	if err != nil || len(blobs) != 1 || blobs[0].LastUsed.Before(before) {
		t.Errorf("got %v, %v; want one blob, last used since %v", blobs, err, before)
	}
}
