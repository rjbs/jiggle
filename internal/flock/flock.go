// Package flock takes locks on files, by flock(2), for one process at a time
// to do something: serve a library, or build or sync a site.
//
// A lock is given up when its process ends, however it ends, so a lock file
// left behind means nothing, and is never removed.
package flock

import (
	"errors"
	"fmt"
	"os"
	"syscall"
)

// ErrHeld is the error when another holds the lock.
var ErrHeld = errors.New("the lock is held by another")

// Take takes the lock on the file at path, making the file if it isn't
// there, and returns a function that gives the lock up.  It doesn't wait:
// if another holds the lock, the error is ErrHeld.
func Take(path string) (release func(), err error) {
	f, err := os.OpenFile(path, os.O_RDWR|os.O_CREATE, 0o644)
	if err != nil {
		return nil, err
	}
	if err := syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		f.Close()
		if errors.Is(err, syscall.EWOULDBLOCK) {
			return nil, ErrHeld
		}
		return nil, fmt.Errorf("locking %s: %w", path, err)
	}
	return func() { f.Close() }, nil
}
