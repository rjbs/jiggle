package site

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"strconv"
	"testing"
)

// viewerLeaves opens the full-screen viewer on the page at start, steps
// forward some photos, and closes it as how says, by way of
// testdata/viewer-browser.mjs.  That must leave the browser on the page at
// path, titled title, with /albums/, where it was before start, one step
// back.
func viewerLeaves(t *testing.T, url, start string, steps int, how, path, title string) {
	t.Helper()
	cmd := exec.Command("node", "testdata/viewer-browser.mjs", url, start, strconv.Itoa(steps), how)
	cmd.Stderr = os.Stderr
	report, err := cmd.Output()
	if err != nil {
		t.Fatalf("the browser: %v\n%s", err, report)
	}
	var seen struct {
		Path, Title, Back string
		Errors            []string
	}
	if err := json.Unmarshal(report, &seen); err != nil {
		t.Fatalf("no report from the browser: %s", report)
	}

	if seen.Path != path || seen.Title != title {
		t.Errorf("%s, %d on, %s: left on %s (%s), want %s (%s)", start, steps, how, seen.Path, seen.Title, path, title)
	}
	if seen.Back != "/albums/" {
		t.Errorf("%s, %d on, %s: back goes to %s, want /albums/", start, steps, how, seen.Back)
	}
	if len(seen.Errors) > 0 {
		t.Errorf("%s, %d on, %s: errors: %q", start, steps, how, seen.Errors)
	}
}

// TestViewerInABrowser needs Playwright, as the server's browser tests do:
// set JIGGLE_PLAYWRIGHT to a directory where it's installed.
func TestViewerInABrowser(t *testing.T) {
	if os.Getenv("JIGGLE_PLAYWRIGHT") == "" {
		t.Skip("set JIGGLE_PLAYWRIGHT to run browser tests")
	}
	if _, err := exec.LookPath("node"); err != nil {
		t.Skip("no node")
	}

	f := newFixture(t)
	f.photo("aaaa0001", `title = 'one'`)
	f.photo("bbbb0002", `title = 'two'`)
	f.photo("cccc0003", `title = 'three'`)
	f.album("trip", "Trip", "aaaa0001", "bbbb0002", "cccc0003")
	f.build()
	server := httptest.NewServer(http.FileServer(http.Dir(f.out())))
	t.Cleanup(server.Close)

	const album, one, two, three = "/albums/trip/", "/albums/trip/aaaa0001/", "/albums/trip/bbbb0002/", "/albums/trip/cccc0003/"
	viewerLeaves(t, server.URL, one, 2, "escape", three, "three")
	viewerLeaves(t, server.URL, one, 2, "button", three, "three")
	viewerLeaves(t, server.URL, one, 2, "back", three, "three")
	viewerLeaves(t, server.URL, two, 0, "escape", two, "two")
	viewerLeaves(t, server.URL, album, 2, "escape", album, "Trip")
}
