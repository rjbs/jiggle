package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"os"

	"github.com/rjbs/jiggle/internal/store"
)

func runInit(ctx context.Context, args []string) error {
	fs := flag.NewFlagSet("init", flag.ExitOnError)
	dbPath := fs.String("db", "", "the database to make, which must not exist yet")
	parse(fs, args, "db")

	// Create would make an empty file it then refused, and leave it there.
	if _, err := os.Stat(*dbPath); err == nil {
		return fmt.Errorf("%s already exists", *dbPath)
	} else if !errors.Is(err, os.ErrNotExist) {
		return err
	}

	s, err := store.Create(*dbPath)
	if err != nil {
		return err
	}
	return s.Close()
}
