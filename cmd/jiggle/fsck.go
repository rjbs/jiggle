package main

import (
	"context"
	"flag"
	"fmt"
	"os"
	"os/signal"
	"time"

	"github.com/rjbs/jiggle/internal/fsck"
)

// runFsck checks a library's files against its database, and prints what
// it finds.  It fails if there's a fault, so that a timer can tell.
func runFsck(ctx context.Context, args []string) error {
	fs := flag.NewFlagSet("fsck", flag.ExitOnError)
	dbPath := fs.String("db", "", "the database, which a server may be running on")
	library := fs.String("library", "", "the library, where the originals and renditions are")
	verify := fs.Bool("verify", false, "read every file, to find any whose bytes have changed; this takes as long as reading the whole library")
	parse(fs, args, "db", "library")

	ctx, stop := signal.NotifyContext(ctx, os.Interrupt)
	defer stop()

	faults, notes := 0, 0
	opts := fsck.Options{
		DB: *dbPath, Library: *library, Verify: *verify,
		Found: func(f fsck.Finding) {
			if f.IsFault() {
				faults++
			} else {
				notes++
			}
			if f.What == "" {
				fmt.Printf("%s: %s\n", f.Kind, f.Detail)
			} else {
				fmt.Printf("%s: %s (%s)\n", f.Kind, f.What, f.Detail)
			}
		},
	}
	if *verify {
		last := time.Now()
		opts.Progress = func(done, blobs int, doneBytes, bytes int64) {
			if time.Since(last) >= time.Minute {
				last = time.Now()
				fmt.Fprintf(os.Stderr, "verified %d of %d blobs, %s of %s\n", done, blobs, size(doneBytes), size(bytes))
			}
		}
	}

	sum, err := fsck.Check(ctx, opts)
	if err != nil {
		return err
	}
	fmt.Printf("checked %d blob(s), %s, and %d file(s): %d fault(s), and %d photo(s) to look at\n",
		sum.Blobs, size(sum.Bytes), sum.Files, faults, notes)
	if sum.New > 0 {
		fmt.Printf("%d file(s) with no record are less than an hour old, and may be about to have one\n", sum.New)
	}
	if !*verify {
		fmt.Println("the files' bytes weren't checked; --verify checks them")
	}
	if faults > 0 {
		return fmt.Errorf("found %d fault(s)", faults)
	}
	return nil
}
