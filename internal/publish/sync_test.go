package publish

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/rjbs/jiggle/internal/site"
	"github.com/rjbs/jiggle/internal/store"
)

// A syncCase is a site, in some state, and settings saying where it's
// published.
type syncCase struct {
	settings map[string]string
	noSite   bool
	building bool
	locked   bool
}

// syncRefuses checks that a dry run of a sync of the case's site, to the
// target given, is refused with an error that says the given thing.
func syncRefuses(t *testing.T, c syncCase, to, says string) {
	t.Helper()
	dir := t.TempDir()
	s, err := store.Create(filepath.Join(dir, "jiggle.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	for name, value := range c.settings {
		if _, err := s.DB.Exec(`INSERT INTO setting (name, value) VALUES (?, ?)`, name, value); err != nil {
			t.Fatal(err)
		}
	}
	siteDir := filepath.Join(dir, "site")
	if !c.noSite {
		os.Mkdir(siteDir, 0o755)
	}
	if c.building {
		os.WriteFile(siteDir+".manifest.json.building", nil, 0o644)
	}
	if c.locked {
		release, err := site.Lock(siteDir)
		if err != nil {
			t.Fatal(err)
		}
		defer release()
	}

	_, err = Sync(context.Background(), Request{DB: s.DB, Site: siteDir, To: to, DryRun: true})
	if err == nil || !strings.Contains(err.Error(), says) {
		t.Errorf("syncing %+v to %q: %v, want an error saying %q", c, to, err, says)
	}
}

func TestSyncRefuses(t *testing.T) {
	rsync := map[string]string{SettingRsyncTarget: "host:/www/"}
	both := map[string]string{SettingRsyncTarget: "host:/www/", SettingBunnyZone: "photos"}

	syncRefuses(t, syncCase{}, "", "nothing to sync to")
	syncRefuses(t, syncCase{settings: both}, "", "choose one")
	syncRefuses(t, syncCase{settings: rsync}, "bunny", "has no bunny target")
	syncRefuses(t, syncCase{settings: rsync}, "ftp", "must be rsync or bunny")
	syncRefuses(t, syncCase{settings: rsync, noSite: true}, "", "build it first")
	syncRefuses(t, syncCase{settings: rsync, building: true}, "", "didn't finish")
	syncRefuses(t, syncCase{settings: rsync, locked: true}, "", "under way")
}
