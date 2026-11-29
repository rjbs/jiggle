package flock

import (
	"errors"
	"path/filepath"
	"testing"
)

func TestTake(t *testing.T) {
	path := filepath.Join(t.TempDir(), "x.lock")
	release, err := Take(path)
	if err != nil {
		t.Fatalf("first: %v", err)
	}
	if _, err := Take(path); !errors.Is(err, ErrHeld) {
		t.Errorf("second, while the first held it: %v", err)
	}
	release()
	again, err := Take(path)
	if err != nil {
		t.Fatalf("after release: %v", err)
	}
	again()
}
