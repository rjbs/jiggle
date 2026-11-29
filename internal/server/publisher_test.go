package server

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/rjbs/gizmo/jmaptest"

	"github.com/rjbs/jiggle/internal/site"
)

// publishingFixture is a fixture whose server builds its site in the
// fixture's directory, which it publishes to a Bunny zone, and is taking
// jobs.  Without Bunny's secrets, a sync fails, but a dry run needs none.
func publishingFixture(t *testing.T) *fixture {
	t.Helper()
	f := newFixtureWith(t, func(cfg *Config) {
		cfg.DBPath = filepath.Join(cfg.Library, "jiggle.sqlite")
		cfg.Site = filepath.Join(cfg.Library, "site")
		cfg.NoSearch = true
	})
	f.exec(`INSERT INTO setting (name, value) VALUES ('publish.bunny.zone', 'photos'), ('publish.bunny.pull_zone_id', '77')`)
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { f.srv.Publish(ctx); close(done) }()
	t.Cleanup(func() { cancel(); <-done })
	f.settledSite()
	return f
}

// starts calls a method that starts a job, and checks that it's refused
// with the given error type, or, given none, that it's accepted.
func (f *fixture) starts(method string, args jmaptest.Args, errorType string) {
	f.t.Helper()
	got := f.Request(jmaptest.Do(method, args)).Sentence(0)
	if errorType != "" {
		got.AssertError(errorType)
	} else {
		got.AssertNamed(method)
	}
}

// settledSite waits until no job is under way, and there's a plan, and
// gives the Site as Site/get then says it is.
func (f *fixture) settledSite() Site {
	f.t.Helper()
	for range 500 {
		var got struct{ List []Site }
		f.Request(jmaptest.Do("Site/get", nil)).Sentence(0).AssertNamed("Site/get").Decode(&got)
		if len(got.List) != 1 {
			f.t.Fatalf("Site/get gave %d sites", len(got.List))
		}
		if s := got.List[0]; s.Running == nil && s.Plan != nil {
			return s
		}
		time.Sleep(10 * time.Millisecond)
	}
	f.t.Fatal("a job never finished")
	return Site{}
}

// failed checks that a job finished, and failed or not, saying so.
func failed(t *testing.T, desc string, j *Job, says string) {
	t.Helper()
	switch {
	case j == nil:
		t.Errorf("%s: no such job", desc)
	case j.Finished == nil:
		t.Errorf("%s: not finished", desc)
	case says == "" && j.Error != nil:
		t.Errorf("%s: failed: %s", desc, *j.Error)
	case says != "" && (j.Error == nil || !strings.Contains(*j.Error, says)):
		t.Errorf("%s: error %v, want one saying %q", desc, j.Error, says)
	}
}

func TestSiteNotBuiltHere(t *testing.T) {
	f := newFixture(t)
	f.starts("Site/build", nil, "notConfigured")
	f.starts("Site/sync", nil, "notConfigured")
}

func TestSiteBuildAndSync(t *testing.T) {
	f := publishingFixture(t)

	f.starts("Site/build", nil, "")
	built := f.settledSite()
	failed(t, "the build", built.LastBuild, "")
	if _, err := os.Stat(filepath.Join(f.dir, "site", "index.html")); err != nil {
		t.Errorf("the build made no home page")
	}
	if p := built.Plan; p.Target != "bunny" || p.Upload == 0 || p.Delete != 0 || p.Error != nil {
		t.Errorf("the plan after the build: %+v", p)
	}

	f.starts("Site/sync", jmaptest.Args{"dryRun": true}, "")
	tried := f.settledSite()
	if tried.LastSync != nil {
		t.Errorf("a dry run counts as the last sync")
	}

	f.starts("Site/sync", nil, "")
	failed(t, "a sync without secrets", f.settledSite().LastSync, "no Bunny storage password")
}

func TestSiteBuildWhileLocked(t *testing.T) {
	f := publishingFixture(t)
	release, err := site.Lock(filepath.Join(f.dir, "site"))
	if err != nil {
		t.Fatal(err)
	}
	defer release()
	f.starts("Site/build", nil, "")
	failed(t, "a build of a locked site", f.settledSite().LastBuild, "under way")
}
