package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"os"
	"os/signal"
	"time"

	"github.com/rjbs/jiggle/internal/store"
)

// expireAfter is how long a blob is kept once nothing uses it.
const expireAfter = 30 * 24 * time.Hour

// runExpire removes the blobs that nothing has used for thirty days, or,
// without --really, says which they are.  See ExpireBlob in the store
// package for why it can run beside a server.
func runExpire(ctx context.Context, args []string) error {
	fs := flag.NewFlagSet("expire", flag.ExitOnError)
	dbPath := fs.String("db", "", "the database, which a server may be running on")
	library := fs.String("library", "", "the library, where the originals and renditions are")
	really := fs.Bool("really", false, "remove the blobs; without this, only say which would be removed")
	parse(fs, args, "db", "library")

	s, err := store.Open(*dbPath)
	if err != nil {
		return err
	}
	defer s.Close()

	// An interrupt stops it between one blob and the next.
	ctx, stop := signal.NotifyContext(ctx, os.Interrupt)
	defer stop()

	blobs, err := s.UnusedBlobs(ctx)
	if err != nil {
		return err
	}
	cutoff := time.Now().Add(-expireAfter)

	var expired, waiting tally
	failed := 0
	for _, b := range blobs {
		if b.LastUsed.After(cutoff) {
			waiting.add(b)
			continue
		}
		did := "would remove"
		if *really {
			if ctx.Err() != nil {
				break
			}
			removed, err := s.ExpireBlob(context.WithoutCancel(ctx), *library, b.ID, cutoff)
			if err != nil {
				fmt.Fprintf(os.Stderr, "not removed: %s: %v\n", b.Path, err)
				failed++
				continue
			}
			if !removed {
				continue // It's been used since.
			}
			did = "removed"
		}
		expired.add(b)
		fmt.Printf("%s %s (%s, unused since %s)\n", did, b.Path, size(b.Bytes), b.LastUsed.Local().Format(time.DateOnly))
	}

	if *really {
		fmt.Printf("removed %s\n", expired)
	} else {
		fmt.Printf("dry run done; with --really, would remove %s\n", expired)
	}
	if waiting.originals+waiting.renditions > 0 {
		fmt.Printf("unused for less than 30 days, and kept: %s\n", waiting)
	}
	if ctx.Err() != nil {
		return errors.New("interrupted")
	}
	if failed > 0 {
		return fmt.Errorf("%d blob(s) could not be removed", failed)
	}
	return nil
}

// tally counts blobs, by kind, and adds up their sizes.
type tally struct {
	originals, renditions int
	bytes                 int64
}

func (t *tally) add(b store.UnusedBlob) {
	if b.IsOriginal() {
		t.originals++
	} else {
		t.renditions++
	}
	t.bytes += b.Bytes
}

func (t tally) String() string {
	return fmt.Sprintf("%d original(s) and %d rendition(s), %s", t.originals, t.renditions, size(t.bytes))
}

// size gives a number of bytes as a person would say it, like 3.4 MB.
func size(bytes int64) string {
	if bytes < 1000 {
		return fmt.Sprintf("%d B", bytes)
	}
	n, unit := float64(bytes)/1000, 0
	for n >= 999.95 && unit < 3 {
		n /= 1000
		unit++
	}
	return fmt.Sprintf("%.1f %s", n, []string{"kB", "MB", "GB", "TB"}[unit])
}
