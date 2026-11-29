package server

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"

	"github.com/rjbs/jiggle/internal/flock"
)

// What a server needs of its library before it begins, and doesn't need of
// it in tests.

// LockFile is the file in a library that a server holds a lock on while it
// serves it.
const LockFile = "serve.lock"

// Lock takes the library for one server, and returns a function that gives
// it up.  It fails if another server has it.  Two servers of one library
// would both work on its imports, and each would take what the other has
// left in its staging directories for leftovers.
func Lock(library string) (unlock func(), err error) {
	unlock, err = flock.Take(filepath.Join(library, LockFile))
	if errors.Is(err, flock.ErrHeld) {
		return nil, fmt.Errorf("another server is serving the library %s", library)
	}
	return unlock, err
}

// staging is the directories, relative to the library, that files are
// kept in while they're being made: uploads arriving, and renditions being
// made.
var staging = []string{
	filepath.Join("originals", "incoming"),
	filepath.Join("renditions", "making"),
}

// Tidy removes what a server that stopped suddenly left in the library's
// staging directories, and returns how many files it removed.  Call it
// only with the library locked, before serving: then nothing in them is
// still being written.
func Tidy(library string) (int, error) {
	removed := 0
	for _, dir := range staging {
		entries, err := os.ReadDir(filepath.Join(library, dir))
		if errors.Is(err, os.ErrNotExist) {
			continue
		}
		if err != nil {
			return removed, err
		}
		for _, e := range entries {
			if err := os.RemoveAll(filepath.Join(library, dir, e.Name())); err != nil {
				return removed, err
			}
			removed++
		}
	}
	return removed, nil
}
