package server

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"syscall"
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
//
// The lock is an flock, so it's given up when the process ends, however it
// ends, and the file left behind means nothing.
func Lock(library string) (unlock func(), err error) {
	path := filepath.Join(library, LockFile)
	f, err := os.OpenFile(path, os.O_RDWR|os.O_CREATE, 0o644)
	if err != nil {
		return nil, err
	}
	if err := syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		f.Close()
		if errors.Is(err, syscall.EWOULDBLOCK) {
			return nil, fmt.Errorf("another server is serving the library %s", library)
		}
		return nil, fmt.Errorf("locking %s: %w", path, err)
	}
	return func() { f.Close() }, nil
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
