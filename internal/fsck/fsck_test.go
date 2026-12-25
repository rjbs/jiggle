package fsck

import (
	"context"
	"crypto/sha256"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/rjbs/jiggle/internal/store"
)

// library is a library made for a test, with one photo, p1: a sound one,
// whose original is originals/p1.jpg, and whose one rendition is
// derived/p1.webp.
type library struct {
	t   *testing.T
	dir string
	s   *store.Store
}

func newLibrary(t *testing.T) *library {
	t.Helper()
	dir := t.TempDir()
	s, err := store.Create(filepath.Join(dir, "jiggle.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.Close() })
	l := &library{t, dir, s}

	original, rendition := l.blob("O", "originals/p1.jpg"), l.blob("R", "derived/p1.webp")
	l.exec(`INSERT INTO photo (id, type, title, taken, visibility, blob_id, created_modseq, modseq)
		VALUES ('p1', 'photo', 'One', '2026-07-01T10:00:00', 'public', ?, 1, 1)`, original)
	l.exec(`INSERT INTO photo_rendition VALUES ('p1', '500.webp', ?, ?, '1', 0, 1, 1)`, rendition, original)
	return l
}

func (l *library) exec(query string, args ...any) {
	l.t.Helper()
	if _, err := l.s.DB.Exec(query, args...); err != nil {
		l.t.Fatalf("%s: %v", query, err)
	}
}

// file writes a file whose content is its own path, dated yesterday.
func (l *library) file(path string) {
	l.t.Helper()
	l.write(path, path)
	yesterday := time.Now().AddDate(0, 0, -1)
	if err := os.Chtimes(filepath.Join(l.dir, path), yesterday, yesterday); err != nil {
		l.t.Fatal(err)
	}
}

func (l *library) write(path, content string) {
	l.t.Helper()
	full := filepath.Join(l.dir, path)
	if err := os.MkdirAll(filepath.Dir(full), 0o755); err != nil {
		l.t.Fatal(err)
	}
	if err := os.WriteFile(full, []byte(content), 0o644); err != nil {
		l.t.Fatal(err)
	}
}

// blob writes such a file, and records it as a blob, and returns its id.
func (l *library) blob(letter, path string) string {
	l.t.Helper()
	l.file(path)
	id := fmt.Sprintf("%s%x", letter, sha256.Sum256([]byte(path)))
	l.exec(`INSERT INTO blob (id, bytes, ext, path) VALUES (?, ?, '', ?)`, id, len(path), path)
	return id
}

func (l *library) remove(path string) {
	l.t.Helper()
	if err := os.RemoveAll(filepath.Join(l.dir, path)); err != nil {
		l.t.Fatal(err)
	}
}

// finds checks what is found in a library that something has been done to,
// each finding given as "kind: what (detail)".
func finds(t *testing.T, desc string, verify bool, do func(*library), want ...string) {
	t.Helper()
	l := newLibrary(t)
	do(l)
	var got []string
	_, err := Check(context.Background(), Options{
		DB: filepath.Join(l.dir, "jiggle.sqlite"), Library: l.dir, Verify: verify,
		Found: func(f Finding) { got = append(got, fmt.Sprintf("%s: %s (%s)", f.Kind, f.What, f.Detail)) },
	})
	if err != nil {
		t.Errorf("%s: %v", desc, err)
	}
	if !slices.Equal(got, want) {
		t.Errorf("%s: found\n  %s\nwant\n  %s", desc, strings.Join(got, "\n  "), strings.Join(want, "\n  "))
	}
}

const quick, verify = false, true

func TestFindings(t *testing.T) {
	swapped := func(l *library) { l.write("originals/p1.jpg", "0riginals/p1.jpg") }

	finds(t, "a sound library", quick, func(l *library) {})
	finds(t, "a sound library, verified", verify, func(l *library) {})

	finds(t, "a missing original", quick, func(l *library) { l.remove("originals/p1.jpg") },
		"missing: originals/p1.jpg (there's no such file; it's the original of photo p1)")
	finds(t, "a missing rendition", verify, func(l *library) { l.remove("derived/p1.webp") },
		"missing: derived/p1.webp (there's no such file; it's 500.webp of photo p1)")
	finds(t, "a missing blob that nothing uses", quick, func(l *library) { l.blob("O", "originals/x"); l.remove("originals/x") },
		"missing: originals/x (there's no such file; it's not in use)")

	finds(t, "a file cut short", quick, func(l *library) { l.write("originals/p1.jpg", "short") },
		"damaged: originals/p1.jpg (it's 5 bytes, and should be 16; it's the original of photo p1)")
	finds(t, "changed bytes, unverified", quick, swapped)
	finds(t, "changed bytes", verify, swapped,
		fmt.Sprintf("damaged: originals/p1.jpg (its bytes have changed: their digest is now %x; it's the original of photo p1)",
			sha256.Sum256([]byte("0riginals/p1.jpg"))))

	finds(t, "files with no record", quick,
		func(l *library) {
			l.file("originals/ab/x.jpg")
			l.file("renditions/ab/y.webp")
			l.file("derived/z.json")
		},
		"no record: originals/ab/x.jpg (18 bytes)", "no record: renditions/ab/y.webp (20 bytes)", "no record: derived/z.json (14 bytes)")
	finds(t, "a new file with no record", quick, func(l *library) { l.write("originals/x.jpg", "x") })
	finds(t, "files that needn't have one", quick,
		func(l *library) { l.file("originals/incoming/x"); l.file("renditions/making/y"); l.file("site/z") })

	finds(t, "a photo with no date", quick, func(l *library) { l.exec(`UPDATE photo SET taken = NULL`) },
		"no date: p1 (One)")
	finds(t, "a first import that failed", quick,
		func(l *library) {
			l.exec(`INSERT INTO photo (id, type, visibility, import_blob_id, import_name, import_error, created_modseq, modseq)
				VALUES ('p2', 'photo', 'pending', ?, 'x.jpg', 'it broke', 2, 2)`, l.blob("O", "originals/x.jpg"))
		},
		"no original: p2 (x.jpg: its import failed: it broke)")

	finds(t, "a row that refers to nothing", quick,
		func(l *library) {
			l.exec(`PRAGMA foreign_keys = 0; INSERT INTO photo_tag VALUES ('nobody', 'x'); PRAGMA foreign_keys = 1`)
		},
		"database:  (a row refers to a row that isn't there)")
}

// A root that's a link to a directory elsewhere is followed.
func TestLinkedRoot(t *testing.T) {
	finds(t, "originals kept elsewhere", quick,
		func(l *library) {
			l.file("originals/stray")
			elsewhere := filepath.Join(l.t.TempDir(), "originals")
			if err := os.Rename(filepath.Join(l.dir, "originals"), elsewhere); err != nil {
				l.t.Fatal(err)
			}
			if err := os.Symlink(elsewhere, filepath.Join(l.dir, "originals")); err != nil {
				l.t.Fatal(err)
			}
		},
		"no record: originals/stray (15 bytes)")
}

func TestWrongLibrary(t *testing.T) {
	l := newLibrary(t)
	_, err := Check(context.Background(), Options{
		DB: filepath.Join(l.dir, "jiggle.sqlite"), Library: t.TempDir(),
		Found: func(f Finding) { t.Errorf("found %v", f) },
	})
	if err == nil || !strings.Contains(err.Error(), "doesn't look like this database's library") {
		t.Errorf("got the error %v", err)
	}
}
