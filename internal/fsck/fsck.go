// Package fsck checks a library's files against its database, and says what
// is wrong.  It only looks: it changes neither.
package fsck

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"time"

	"github.com/rjbs/gizmo/sqlitekit"

	"github.com/rjbs/jiggle/internal/store"
)

// roots are the library's directories in which every file is a blob's.  The
// last is only in a library that began with Perl jiggle.
var roots = []string{"originals", "renditions", "derived"}

// staging are directories within those, for files on their way to being
// blobs.  A server clears them as it starts.
var staging = []string{"originals/incoming", "renditions/making"}

// newFile is how long after a file was written its having no record is held
// against it.  A server puts a file in place just before it records it.
const newFile = time.Hour

// Kind is a kind of finding.
type Kind string

// Each of these is a fault: something that should never be so.
const (
	Database Kind = "database"  // SQLite finds the database corrupt
	Missing  Kind = "missing"   // a blob has no file
	Damaged  Kind = "damaged"   // a blob's file isn't the bytes it was, or can't be read
	NoRecord Kind = "no record" // a file is no blob's
)

// Each of these is a photo that could use a person's attention.
const (
	NoOriginal Kind = "no original" // its first import failed
	NoDate     Kind = "no date"
)

// Finding is one thing found.  What is the path of a file, relative to the
// library; or a photo's id; or, for the database, empty.
type Finding struct {
	Kind   Kind
	What   string
	Detail string
}

// IsFault reports whether the finding is a fault in the library, and not
// just something about a photo.
func (f Finding) IsFault() bool { return f.Kind != NoOriginal && f.Kind != NoDate }

// Options say what to check, and how.
type Options struct {
	DB      string // the database's path
	Library string

	// Verify has every blob's file read, to see that its bytes have the
	// digest that is the blob's id.  Without it, only their sizes are
	// checked.
	Verify bool

	// Found is called with each thing found, and Progress, if set, after
	// each blob is checked, with how many have been, and their bytes, out
	// of how many.
	Found    func(Finding)
	Progress func(done, blobs int, doneBytes, bytes int64)
}

// Summary is what was checked.
type Summary struct {
	Files int // in the library
	New   int // of those, files with no record that are too new to judge
	Blobs int // in the database
	Bytes int64
}

type blobRow struct {
	id, path string
	bytes    int64
}

type file struct {
	path string // relative to the library, with slashes
	info fs.FileInfo
}

// Check checks a library.  It's safe while a server is running, and while
// blobs expire: what looks wrong is looked up again, in case it was only on
// its way to being right.
func Check(ctx context.Context, opts Options) (*Summary, error) {
	if _, err := os.Stat(opts.DB); err != nil {
		return nil, err
	}
	db, err := sqlitekit.OpenReadOnly(opts.DB)
	if err != nil {
		return nil, err
	}
	defer db.Close()

	if err := store.CheckDatabase(ctx, db); err != nil {
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		opts.Found(Finding{Database, "", err.Error()})
	}

	// The files are listed before the blobs, so that a blob made meanwhile
	// can only be one whose file wasn't listed, and not a file that seems
	// to be no blob's.
	files, err := listFiles(ctx, opts.Library)
	if err != nil {
		return nil, err
	}
	blobs, err := listBlobs(ctx, db)
	if err != nil {
		return nil, err
	}
	if _, err := os.Stat(filepath.Join(opts.Library, "originals")); err != nil && len(blobs) > 0 {
		return nil, fmt.Errorf("%s doesn't look like this database's library: %w", opts.Library, err)
	}

	sum := &Summary{Files: len(files), Blobs: len(blobs)}
	recorded := map[string]bool{}
	for _, b := range blobs {
		recorded[b.path] = true
		sum.Bytes += b.bytes
	}
	for _, f := range files {
		switch {
		case recorded[f.path]:
		case gone(opts.Library, f.path): // Its blob has expired since.
		case time.Since(f.info.ModTime()) < newFile:
			sum.New++
		case !f.info.Mode().IsRegular():
			opts.Found(Finding{NoRecord, f.path, "not a regular file"})
		default:
			opts.Found(Finding{NoRecord, f.path, fmt.Sprintf("%d bytes", f.info.Size())})
		}
	}

	var doneBytes int64
	for i, b := range blobs {
		if err := ctx.Err(); err != nil {
			return sum, err
		}
		if kind, why := checkBlob(ctx, opts, b); why != "" {
			if ctx.Err() != nil {
				return sum, ctx.Err()
			}
			detail, still, err := explain(ctx, db, b)
			if err != nil {
				return sum, err
			}
			if still {
				opts.Found(Finding{kind, b.path, why + "; it's " + detail})
			}
		}
		doneBytes += b.bytes
		if opts.Progress != nil {
			opts.Progress(i+1, len(blobs), doneBytes, sum.Bytes)
		}
	}

	return sum, checkPhotos(ctx, db, opts.Found)
}

func gone(library, path string) bool {
	_, err := os.Lstat(filepath.Join(library, filepath.FromSlash(path)))
	return errors.Is(err, fs.ErrNotExist)
}

// listFiles lists everything in the library's roots that isn't a directory,
// but for what is in staging.
func listFiles(ctx context.Context, library string) ([]file, error) {
	var files []file
	for _, root := range roots {
		// A root may be a link to a directory elsewhere, which WalkDir
		// wouldn't follow.
		dir, err := filepath.EvalSymlinks(filepath.Join(library, root))
		if errors.Is(err, fs.ErrNotExist) {
			continue
		}
		if err != nil {
			return nil, err
		}
		err = filepath.WalkDir(dir, func(full string, d fs.DirEntry, err error) error {
			if err != nil {
				if errors.Is(err, fs.ErrNotExist) {
					return nil // It went while we were looking.
				}
				return err
			}
			if err := ctx.Err(); err != nil {
				return err
			}
			rel, err := filepath.Rel(dir, full)
			if err != nil {
				return err
			}
			path := root + "/" + filepath.ToSlash(rel)
			if d.IsDir() {
				if slices.Contains(staging, path) {
					return fs.SkipDir
				}
				return nil
			}
			info, err := d.Info()
			if errors.Is(err, fs.ErrNotExist) {
				return nil
			}
			if err != nil {
				return err
			}
			files = append(files, file{path, info})
			return nil
		})
		if err != nil {
			return nil, err
		}
	}
	return files, nil
}

func listBlobs(ctx context.Context, db *sql.DB) ([]blobRow, error) {
	rows, err := db.QueryContext(ctx, `SELECT id, path, bytes FROM blob ORDER BY path`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var blobs []blobRow
	for rows.Next() {
		var b blobRow
		if err := rows.Scan(&b.id, &b.path, &b.bytes); err != nil {
			return nil, err
		}
		blobs = append(blobs, b)
	}
	return blobs, rows.Err()
}

// checkBlob checks a blob's file, and says what is wrong with it, or
// nothing.
func checkBlob(ctx context.Context, opts Options, b blobRow) (Kind, string) {
	path := filepath.Join(opts.Library, filepath.FromSlash(b.path))
	info, err := os.Stat(path)
	switch {
	case errors.Is(err, fs.ErrNotExist):
		return Missing, "there's no such file"
	case err != nil:
		return Damaged, err.Error()
	case !info.Mode().IsRegular():
		return Damaged, "it's not a regular file"
	case info.Size() != b.bytes:
		return Damaged, fmt.Sprintf("it's %d bytes, and should be %d", info.Size(), b.bytes)
	case !opts.Verify:
		return "", ""
	}

	digest, err := digestOf(ctx, path)
	switch {
	case errors.Is(err, fs.ErrNotExist):
		return Missing, "there's no such file"
	case err != nil:
		return Damaged, err.Error()
	case digest != b.id[1:]:
		return Damaged, "its bytes have changed: their digest is now " + digest
	}
	return "", ""
}

// ctxReader is a reader that fails once its context is done, so that an
// interrupt needn't wait for the end of a long video.
type ctxReader struct {
	ctx context.Context
	r   io.Reader
}

func (r ctxReader) Read(p []byte) (int, error) {
	if err := r.ctx.Err(); err != nil {
		return 0, err
	}
	return r.r.Read(p)
}

func digestOf(ctx context.Context, path string) (string, error) {
	f, err := os.Open(path)
	if err != nil {
		return "", err
	}
	defer f.Close()
	hash := sha256.New()
	if _, err := io.Copy(hash, ctxReader{ctx, f}); err != nil {
		return "", err
	}
	return hex.EncodeToString(hash.Sum(nil)), nil
}

// explain says what a blob is for, and whether it's still a blob: one may
// have expired since the blobs were listed.
func explain(ctx context.Context, db *sql.DB, b blobRow) (detail string, still bool, err error) {
	if err := db.QueryRowContext(ctx, `SELECT EXISTS (SELECT 1 FROM blob WHERE id = ?)`, b.id).Scan(&still); err != nil || !still {
		return "", false, err
	}
	rows, err := db.QueryContext(ctx, `
		SELECT 'the original of photo ' || id FROM photo WHERE blob_id = ?1
		UNION ALL SELECT 'being imported by photo ' || id FROM photo WHERE import_blob_id = ?1
		UNION ALL SELECT name || ' of photo ' || photo_id FROM photo_rendition WHERE blob_id = ?1
		UNION ALL SELECT name || ', being made for photo ' || photo_id FROM import_rendition WHERE blob_id = ?1`, b.id)
	if err != nil {
		return "", false, err
	}
	defer rows.Close()
	var uses []string
	for rows.Next() {
		var use string
		if err := rows.Scan(&use); err != nil {
			return "", false, err
		}
		uses = append(uses, use)
	}
	if len(uses) == 0 {
		uses = []string{"not in use"}
	}
	return strings.Join(uses, ", and "), true, rows.Err()
}

// checkPhotos finds the photos that could use a person's attention.
func checkPhotos(ctx context.Context, db *sql.DB, found func(Finding)) error {
	rows, err := db.QueryContext(ctx, `
		SELECT id, blob_id IS NULL, coalesce(import_error, ''),
		       coalesce(nullif(title, ''), original_name, import_name, 'untitled')
		FROM photo
		WHERE (blob_id IS NULL AND import_error IS NOT NULL) OR (blob_id IS NOT NULL AND taken IS NULL)
		ORDER BY 2 DESC, id`)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var id, importError, name string
		var noOriginal bool
		if err := rows.Scan(&id, &noOriginal, &importError, &name); err != nil {
			return err
		}
		if noOriginal {
			found(Finding{NoOriginal, id, name + ": its import failed: " + importError})
		} else {
			found(Finding{NoDate, id, name})
		}
	}
	return rows.Err()
}
