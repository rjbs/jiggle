package main

import (
	"context"
	"flag"
	"fmt"
	"os"

	"github.com/rjbs/jiggle/internal/store"
)

// runExport writes the library as a tree of TOML files, which is the escape
// hatch: everything the database knows, in files a person or another program
// can read without jiggle or SQLite.  See GH#29.
//
// It changes nothing in the database, and is safe while a server runs.  A
// file is written only when its bytes differ, so running it twice changes
// nothing and the tree can be kept in git.
func runExport(ctx context.Context, args []string) error {
	fs := flag.NewFlagSet("export", flag.ExitOnError)
	dbPath := fs.String("db", "", "the database, which a server may be running on")
	out := fs.String("out", "", "the directory to write the tree into")
	parse(fs, args, "db", "out")

	s, err := store.Open(*dbPath)
	if err != nil {
		return err
	}
	defer s.Close()

	export, err := s.ExportLibrary(ctx)
	if err != nil {
		return err
	}

	stats, err := store.WriteTree(*out, export)
	if err != nil {
		return err
	}
	fmt.Printf("exported %d photo(s) and %d album(s) to %s: %d file(s) written, %d unchanged\n",
		len(export.Photos), len(export.Albums), *out,
		stats.Written, len(export.Photos)+len(export.Albums)+1-stats.Written)
	return nil
}

var _ = os.Stdout
