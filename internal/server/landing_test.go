package server

import (
	"io"
	"net/http"
	"strings"
	"testing"
)

// redirects checks that a GET of from is sent, permanently, to to.
func redirects(t *testing.T, f *fixture, from, to string) {
	t.Helper()
	client := &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	res, err := client.Get(f.BaseURL + from)
	if err != nil {
		t.Fatal(err)
	}
	res.Body.Close()
	if res.StatusCode != http.StatusMovedPermanently || res.Header.Get("Location") != to {
		t.Errorf("GET %s: %d to %q, want %d to %q", from, res.StatusCode, res.Header.Get("Location"), http.StatusMovedPermanently, to)
	}
}

func TestLanding(t *testing.T) {
	f := newFixtureWith(t, func(cfg *Config) {
		cfg.Version = "abc123"
		cfg.Tools = map[string]string{"vips": "vips-8.16.1"}
	})
	f.exec(`INSERT INTO setting (name, value) VALUES ('title', 'Photos'), ('base_url', 'https://photos.example.com')`)
	f.photo("a", "")
	f.photo("b", "visibility = 'private'")
	f.photo("c", "visibility = 'pending'")
	f.photo("d", "visibility = 'pending'")
	broken := f.blob("O", "originals/broken.jpg", "not a photo")
	f.exec(`UPDATE photo SET import_blob_id = ?, import_error = 'damaged' WHERE id = 'd'`, broken)
	f.album("trip", "Trip", "a")

	serves(t, f, "/", "text/html", `<a href="/editor/">Open the editor</a>`)
	serves(t, f, "/", "text/html", `<a href="/editor/?q=pending">2 pending to review</a>`)
	serves(t, f, "/", "text/html", `<a class="bad" href="/editor/?q=failed">1 failed to import</a>`)
	serves(t, f, "/", "text/html", `<dt>Private</dt><dd>1</dd>`)
	serves(t, f, "/", "text/html", `<dt>Unlisted</dt><dd>0</dd>`)
	serves(t, f, "/", "text/html", `<dt>Albums</dt><dd>1</dd>`)
	serves(t, f, "/", "text/html", `<a href="https://photos.example.com">`)
	serves(t, f, "/", "text/html", `<dt>Version</dt><dd>abc123</dd>`)
	serves(t, f, "/", "text/html", `<dt>vips</dt><dd>vips-8.16.1</dd>`)
}

func TestLandingOfNothing(t *testing.T) {
	f := newFixture(t)
	serves(t, f, "/", "text/html", `<dt>Last added</dt><dd>never</dd>`)
	serves(t, f, "/", "text/html", `<title>jiggle</title>`)
}

// The editor was once at /.
func TestEditorMoved(t *testing.T) {
	f := newFixture(t)
	redirects(t, f, "/?q=pending", "/editor/?q=pending")
	redirects(t, f, "/?q=album%3Atrip", "/editor/?q=album%3Atrip")
}

func TestLandingOfTheSite(t *testing.T) {
	serves(t, newFixture(t), "/", "text/html", `<h2>Server</h2>`)
	if body := fetch(t, newFixture(t), "/"); strings.Contains(body, "The site") {
		t.Errorf("a server that doesn't build shows the site")
	}

	f := publishingFixture(t)
	serves(t, f, "/", "text/html", `<dt>Last build</dt><dd>not since the server started</dd>`)
	f.starts("Site/build", nil, "")
	f.settledSite()
	serves(t, f, "/", "text/html", `<dt>Last build</dt><dd><span class="good">done</span> at`)
	serves(t, f, "/", "text/html", `to upload, 0 to delete`)
	serves(t, f, "/", "text/html", `data-confirm="Publish: upload`)
	serves(t, f, "/", "text/html", `public photo(s)`)
}

// fetch gives the body of a GET of path.
func fetch(t *testing.T, f *fixture, path string) string {
	t.Helper()
	res, err := http.Get(f.BaseURL + path)
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	body, _ := io.ReadAll(res.Body)
	return string(body)
}
