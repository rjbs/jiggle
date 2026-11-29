package main

import (
	"context"
	"flag"
	"fmt"
	"os"
	"os/signal"
	"time"

	"github.com/rjbs/jiggle/internal/publish"
	"github.com/rjbs/jiggle/internal/store"
)

// runSync copies a built site to where the database says it's published:
// a web server reached by rsync, or a Bunny storage zone.  See the publish
// package.
//
// Bunny needs two secrets, the storage zone's password and the account's
// API key (for purging the CDN's cache).  They're read from the
// environment, as BUNNY_STORAGE_PASSWORD and BUNNY_API_KEY.
//
// It refuses to run after an interrupted build, whose output may be half
// updated, or while the site is being built.
func runSync(ctx context.Context, args []string) error {
	fs := flag.NewFlagSet("sync", flag.ExitOnError)
	dbPath := fs.String("db", "", "the database, which says where the site is published")
	site := fs.String("site", "", "the built site")
	manifest := fs.String("manifest", "", "the record of what the last build made (default SITE.manifest.json)")
	record := fs.String("record", "", "with bunny, the record of what has been uploaded (default bunny-uploaded.json, beside the manifest)")
	to := fs.String("to", "", "which target to sync to, if more than one: rsync or bunny")
	dryRun := fs.Bool("dry-run", false, "show what would be copied or removed, but change nothing")
	fs.BoolVar(dryRun, "n", false, "the same as --dry-run")
	purgeAll := fs.Bool("purge-all", false, "with bunny, purge the whole pull zone from the CDN, not just what changed")
	parse(fs, args, "db", "site")

	s, err := store.Open(*dbPath)
	if err != nil {
		return err
	}
	defer s.Close()

	// An interrupt stops a sync where it is, with what it did recorded
	// and purged.  A second one stops it dead.
	ctx, stop := signal.NotifyContext(ctx, os.Interrupt)
	defer stop()
	go func() {
		<-ctx.Done()
		stop()
	}()

	log := func(message string) {
		fmt.Println(time.Now().Format("[15:04:05] ") + message)
	}

	out, err := publish.Sync(ctx, publish.Request{
		DB: s.DB, Site: *site, Manifest: *manifest, Record: *record, To: *to,
		DryRun: *dryRun, PurgeAll: *purgeAll,
		BunnyPassword: os.Getenv("BUNNY_STORAGE_PASSWORD"), BunnyAPIKey: os.Getenv("BUNNY_API_KEY"),
		Log: log, Stdout: os.Stdout, Stderr: os.Stderr,
	})
	if out == nil || out.Bunny == nil {
		return err
	}
	result := out.Bunny
	if *dryRun {
		for _, rel := range result.Uploaded {
			fmt.Println("upload", rel)
		}
		for _, rel := range result.Deleted {
			fmt.Println("delete", rel)
		}
		for _, rel := range result.Unpurged {
			fmt.Println("purge", rel)
		}
		log(fmt.Sprintf("dry run done; would upload %d and delete %d, then purge them, and %d left by an earlier sync",
			len(result.Uploaded), len(result.Deleted), len(result.Unpurged)))
		return err
	}

	purged := fmt.Sprintf("%d purge request(s)", result.Purged)
	if result.PurgedAll {
		purged = "purged the whole pull zone"
	}
	log(fmt.Sprintf("synced: %d uploaded, %d deleted; %s", len(result.Uploaded), len(result.Deleted), purged))
	return err
}
