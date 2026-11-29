package publish

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"slices"
	"strings"

	"github.com/rjbs/jiggle/internal/site"
)

// Request is a sync to be done: of which site, to where, and how.
type Request struct {
	// DB is the database, whose settings say where the site is published.
	DB *sql.DB

	// Site is the built site.  Manifest is what the build made, the
	// site's name with ".manifest.json" added if empty, and Record is
	// Bunny's record of what's been uploaded, bunny-uploaded.json beside
	// the manifest if empty.
	Site     string
	Manifest string
	Record   string

	// To is the target, "rsync" or "bunny".  If empty, it's the one the
	// database names; it must be given if the database names both.
	To string

	DryRun   bool
	PurgeAll bool

	// BunnyPassword and BunnyAPIKey are Bunny's secrets: the storage
	// zone's password, and the account's key, for purging.  A dry run
	// needs neither.
	BunnyPassword string
	BunnyAPIKey   string

	// Log is given a line for each thing worth saying.  Stdout and Stderr
	// get rsync's own output.
	Log            func(string)
	Stdout, Stderr io.Writer
}

// Outcome is what a sync did, or with DryRun, would do.  Bunny says which
// paths; rsync says only what its own output says.
type Outcome struct {
	Target string
	Bunny  *SyncResult
}

// Sync syncs a built site to where the database says it's published.  It
// refuses to sync a site whose last build didn't finish, which may be half
// updated, and it locks the site against a build while it syncs; see
// site.Lock.
func Sync(ctx context.Context, req Request) (*Outcome, error) {
	if req.Manifest == "" {
		req.Manifest = strings.TrimRight(req.Site, "/") + ".manifest.json"
	}
	if req.Record == "" {
		req.Record = filepath.Join(filepath.Dir(req.Manifest), "bunny-uploaded.json")
	}
	if req.Log == nil {
		req.Log = func(string) {}
	}

	config, err := LoadConfig(ctx, req.DB)
	if err != nil {
		return nil, err
	}
	targets := config.Targets()
	switch {
	case len(targets) == 0:
		return nil, errors.New("nothing to sync to: the database has no publish.rsync.target and no publish.bunny.zone setting")
	case req.To == "" && len(targets) > 1:
		return nil, errors.New("both rsync and bunny targets are configured; choose one")
	case req.To == "":
		req.To = targets[0]
	case req.To != "rsync" && req.To != "bunny":
		return nil, errors.New("the target must be rsync or bunny")
	case !slices.Contains(targets, req.To):
		return nil, fmt.Errorf("the database has no %s target", req.To)
	}

	if req.To == "bunny" && !req.DryRun {
		switch {
		case req.BunnyPassword == "":
			return nil, errors.New("no Bunny storage password: set BUNNY_STORAGE_PASSWORD")
		case req.BunnyAPIKey == "":
			return nil, errors.New("no Bunny API key: set BUNNY_API_KEY")
		case config.BunnyPullZoneID == "":
			return nil, errors.New("the database has no publish.bunny.pull_zone_id setting")
		}
	}

	if info, err := os.Stat(req.Site); err != nil || !info.IsDir() {
		return nil, fmt.Errorf("no site at %s; build it first", req.Site)
	}
	release, err := site.Lock(req.Site)
	if err != nil {
		return nil, err
	}
	defer release()
	if _, err := os.Stat(req.Manifest + ".building"); err == nil {
		return nil, errors.New("the last build didn't finish, so the site may be half updated; build again first")
	}

	out := &Outcome{Target: req.To}
	if req.To == "rsync" {
		rsync := &Rsync{
			SiteDir: req.Site, Target: config.RsyncTarget, Command: config.RsyncCommand, DryRun: req.DryRun,
			Log: req.Log, Stdout: req.Stdout, Stderr: req.Stderr,
		}
		return out, rsync.Sync(ctx)
	}

	bunny := &Bunny{
		SiteDir: req.Site, Manifest: req.Manifest, Record: req.Record,
		Zone: config.BunnyZone, StorageURL: config.BunnyStorageURL,
		PullZoneID: config.BunnyPullZoneID, PurgeHosts: config.BunnyPurgeHosts,
		Password: req.BunnyPassword, APIKey: req.BunnyAPIKey,
		Log: req.Log,
	}
	out.Bunny, err = bunny.Sync(ctx, SyncOptions{DryRun: req.DryRun, PurgeAll: req.PurgeAll})
	return out, err
}
