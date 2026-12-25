package store

import (
	"context"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"time"
)

// blobReferences is every column that refers to a blob, as table and
// column.  A blob that none of them has is unused.
var blobReferences = [][2]string{
	{"photo", "blob_id"},
	{"photo", "import_blob_id"},
	{"photo_rendition", "blob_id"},
	{"photo_rendition", "original"},
	{"import_rendition", "blob_id"},
	{"import_rendition", "original"},
}

// unused is the SQL condition that nothing refers to a row of blob.
var unused = func() string {
	var conditions []string
	for _, ref := range blobReferences {
		conditions = append(conditions, fmt.Sprintf(`NOT EXISTS (SELECT 1 FROM %s WHERE %s = blob.id)`, ref[0], ref[1]))
	}
	return strings.Join(conditions, " AND ")
}()

// blobTime is the form of blob.last_used.
const blobTime = "2006-01-02T15:04:05Z"

// ErrBlobFileMissing is the error of ExpireBlob when the library hasn't got
// the blob's file.
var ErrBlobFileMissing = errors.New("its file is missing")

// UnusedBlob is a blob that nothing refers to.
type UnusedBlob struct {
	ID       string
	Path     string // relative to the library
	Bytes    int64
	LastUsed time.Time
}

// IsOriginal reports whether the blob is an original, or an upload that
// never became one, and not a rendition.
func (b UnusedBlob) IsOriginal() bool { return strings.HasPrefix(b.ID, "O") }

// UnusedBlobs returns every blob that nothing refers to, the longest unused
// first.
func (s *Store) UnusedBlobs(ctx context.Context) ([]UnusedBlob, error) {
	rows, err := s.DB.QueryContext(ctx, `SELECT id, path, bytes, last_used FROM blob WHERE `+unused+` ORDER BY last_used, id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var blobs []UnusedBlob
	for rows.Next() {
		var b UnusedBlob
		var lastUsed string
		if err := rows.Scan(&b.ID, &b.Path, &b.Bytes, &lastUsed); err != nil {
			return nil, err
		}
		if b.LastUsed, err = time.Parse(blobTime, lastUsed); err != nil {
			return nil, fmt.Errorf("blob %s: %w", b.ID, err)
		}
		blobs = append(blobs, b)
	}
	return blobs, rows.Err()
}

// ExpireBlob removes a blob, its row and its file, if nothing refers to it
// and nothing has since the time given.  It reports whether it did: a blob
// may have been put to use since it was found unused.
//
// This is safe while a server is running.  The file is removed inside the
// transaction that deletes the row, because the transaction keeps out every
// other writer.  Were the file removed after it, a server could meanwhile
// be sent the same file again, find no row, and put the file back, only for
// it to be removed from under its new row.
//
// If the file isn't there, the error is ErrBlobFileMissing, and the row is
// kept.  It may be that the library is the wrong one, or isn't mounted, and
// then deleting rows would lose track of files that are elsewhere.
func (s *Store) ExpireBlob(ctx context.Context, library, id string, since time.Time) (bool, error) {
	tx, err := s.DB.BeginTx(ctx, nil)
	if err != nil {
		return false, err
	}
	defer tx.Rollback()

	rows, err := tx.QueryContext(ctx,
		`DELETE FROM blob WHERE id = ? AND last_used <= ? AND `+unused+` RETURNING path`, id, since.UTC().Format(blobTime))
	if err != nil {
		return false, err
	}
	var path string
	found := rows.Next()
	if found {
		err = rows.Scan(&path)
	}
	if err = errors.Join(err, rows.Err(), rows.Close()); err != nil || !found {
		return false, err
	}

	path = filepath.FromSlash(path)
	if !filepath.IsLocal(path) {
		return false, fmt.Errorf("its path, %s, is outside the library", path)
	}
	if err := os.Remove(filepath.Join(library, path)); errors.Is(err, fs.ErrNotExist) {
		return false, ErrBlobFileMissing
	} else if err != nil {
		return false, err
	}
	if err := tx.Commit(); err != nil {
		return false, fmt.Errorf("its file is removed, but its row isn't: %w", err)
	}
	return true, nil
}
