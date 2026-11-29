package server

import (
	"os"
	"path/filepath"
	"slices"
	"testing"
)

func TestLock(t *testing.T) {
	library := t.TempDir()
	unlock, err := Lock(library)
	if err != nil {
		t.Fatalf("first lock: %v", err)
	}
	if _, err := Lock(library); err == nil {
		t.Errorf("second lock: took it while the first held it")
	}
	unlock()
	again, err := Lock(library)
	if err != nil {
		t.Fatalf("lock after unlock: %v", err)
	}
	again()
}

// tidies makes the files given, relative to a new library, tidies it, and
// checks which files are left and how many it said it removed.
func tidies(t *testing.T, files []string, left []string, removed int) {
	t.Helper()
	library := t.TempDir()
	for _, f := range files {
		path := filepath.Join(library, filepath.FromSlash(f))
		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte("x"), 0o644); err != nil {
			t.Fatal(err)
		}
	}

	n, err := Tidy(library)
	if err != nil {
		t.Fatalf("Tidy: %v", err)
	}
	if n != removed {
		t.Errorf("Tidy said it removed %d, want %d", n, removed)
	}

	var got []string
	filepath.WalkDir(library, func(path string, d os.DirEntry, err error) error {
		if err == nil && !d.IsDir() {
			rel, _ := filepath.Rel(library, path)
			got = append(got, filepath.ToSlash(rel))
		}
		return nil
	})
	slices.Sort(got)
	slices.Sort(left)
	if !slices.Equal(got, left) {
		t.Errorf("left %v, want %v", got, left)
	}
}

func TestTidy(t *testing.T) {
	tidies(t, nil, nil, 0)
	tidies(t,
		[]string{
			"originals/ab/abcd.jpg",
			"originals/incoming/upload-123",
			"renditions/ab/abcd.webp",
			"renditions/making/456.webp",
			"renditions/making/789.mp4",
			"serve.lock",
		},
		[]string{
			"originals/ab/abcd.jpg",
			"renditions/ab/abcd.webp",
			"serve.lock",
		},
		3,
	)
}
