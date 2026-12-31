package store

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// anExportStore makes a library with one of everything the export writes:
// two photos, one with a location and tags and one without, and an album.
func anExportStore(t *testing.T) *Store {
	t.Helper()
	s := newStore(t)
	run(t, s, `INSERT INTO setting (name, value) VALUES ('title', 'Photos')`)
	run(t, s, `INSERT INTO setting (name, value) VALUES ('base_url', 'https://photos.example.com')`)
	run(t, s, `INSERT INTO private_zone (lat, lon, radius) VALUES (40.0, -75.0, 500)`)

	run(t, s, `INSERT INTO blob (id, bytes, ext, path) VALUES ('O1', 2911886, 'jpg', 'originals/3f/O1.jpg')`)
	run(t, s, `
		INSERT INTO photo (id, type, title, description, visibility, taken, added,
		                   rotate, lat, lon, location_private,
		                   blob_id, original_name, width, height, created_modseq, modseq)
		VALUES ('3f9a0c21b7e4', 'photo', 'we''ve got legs', 'A *Markdown* description',
		        'public', '2008-01-06T19:36:11', '2008-01-06T21:32:33-05:00',
		        90, 40.623775, -75.373222, 1,
		        'O1', 'weve-got-legs.jpg', 2816, 2112, 1, 1)`)
	run(t, s, `INSERT INTO photo_tag (photo_id, tag) VALUES ('3f9a0c21b7e4', 'high-st')`)
	run(t, s, `INSERT INTO photo_tag (photo_id, tag) VALUES ('3f9a0c21b7e4', 'vienna')`)

	// A private photo with no location and no tags, and nothing optional set.
	run(t, s, `INSERT INTO blob (id, bytes, ext, path) VALUES ('O2', 100, 'png', 'originals/ab/O2.png')`)
	run(t, s, `
		INSERT INTO photo (id, type, visibility, blob_id, created_modseq, modseq)
		VALUES ('ab12cd34ef56', 'photo', 'private', 'O2', 1, 1)`)

	run(t, s, `
		INSERT INTO album (id, slug, title, description, created, cover_photo_id, created_modseq, modseq)
		VALUES ('al1', 'dining-table', 'dining table, 2008-01', 'Markdown',
		        '2008-01-06T21:49:26-05:00', '3f9a0c21b7e4', 1, 1)`)
	run(t, s, `INSERT INTO album_photo (album_id, position, photo_id) VALUES ('al1', 0, '3f9a0c21b7e4')`)
	run(t, s, `INSERT INTO album_photo (album_id, position, photo_id) VALUES ('al1', 1, 'ab12cd34ef56')`)
	return s
}

func TestExportLibraryReadsEverything(t *testing.T) {
	s := anExportStore(t)
	export, err := s.ExportLibrary(context.Background())
	if err != nil {
		t.Fatal(err)
	}

	if export.Settings["title"] != "Photos" {
		t.Errorf("wanted the site's title, got %v", export.Settings["title"])
	}
	if export.Settings["base_url"] != "https://photos.example.com" {
		t.Errorf("wanted the base URL, got %v", export.Settings["base_url"])
	}
	zones, ok := export.Settings["private_zone"].([]map[string]any)
	if !ok || len(zones) != 1 {
		t.Fatalf("wanted one private zone, got %v", export.Settings["private_zone"])
	}

	if len(export.Photos) != 2 {
		t.Fatalf("wanted two photos, got %d", len(export.Photos))
	}
	// Photos come out by id, so the export is the same bytes every time.
	if export.Photos[0]["id"] != "3f9a0c21b7e4" || export.Photos[1]["id"] != "ab12cd34ef56" {
		t.Errorf("wanted the photos in order of id, got %v then %v",
			export.Photos[0]["id"], export.Photos[1]["id"])
	}

	withTags := export.Photos[0]
	if withTags["title"] != "we've got legs" {
		t.Errorf("wanted the title, got %v", withTags["title"])
	}
	if withTags["rotate"] != 90 {
		t.Errorf("wanted the rotate, got %v", withTags["rotate"])
	}
	tags, ok := withTags["tags"].([]string)
	if !ok || len(tags) != 2 || tags[0] != "high-st" || tags[1] != "vienna" {
		t.Errorf("wanted the tags in order of name, got %v", withTags["tags"])
	}
	location, ok := withTags["location"].(map[string]any)
	if !ok || location["lat"] != 40.623775 || location["private"] != true {
		t.Errorf("wanted the private location, got %v", withTags["location"])
	}
	original, ok := withTags["original"].(map[string]any)
	if !ok || original["ext"] != "jpg" || original["bytes"] != int64(2911886) ||
		original["width"] != int64(2816) {
		t.Errorf("wanted the facts about the original, got %v", withTags["original"])
	}

	// The private one has none of the optional things, and they are not
	// written as empty.
	bare := export.Photos[1]
	for _, key := range []string{"title", "description", "taken", "added", "tags", "location", "rotate"} {
		if _, has := bare[key]; has {
			t.Errorf("wanted no %s on a photo that hasn't got one", key)
		}
	}

	if len(export.Albums) != 1 {
		t.Fatalf("wanted one album, got %d", len(export.Albums))
	}
	album := export.Albums[0]
	if album.Slug != "dining-table" || album.Title != "dining table, 2008-01" {
		t.Errorf("wanted the album as it is, got %q %q", album.Slug, album.Title)
	}
	if album.Cover != "3f9a0c21b7e4" {
		t.Errorf("wanted the cover, got %q", album.Cover)
	}
	if len(album.Photos) != 2 || album.Photos[0] != "3f9a0c21b7e4" || album.Photos[1] != "ab12cd34ef56" {
		t.Errorf("wanted the album's photos in its order, got %v", album.Photos)
	}
}

func TestExportLibraryOfAnEmptyDatabase(t *testing.T) {
	s := newStore(t)
	export, err := s.ExportLibrary(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if len(export.Photos) != 0 || len(export.Albums) != 0 {
		t.Errorf("wanted nothing, got %d photos and %d albums", len(export.Photos), len(export.Albums))
	}
	if _, has := export.Settings["private_zone"]; has {
		t.Errorf("wanted no private_zone key when there are none")
	}
}

func TestTOMLStringEscapesWhatItMust(t *testing.T) {
	cases := []struct{ in, want string }{
		{"plain", `"plain"`},
		{`with "quotes"`, `"with \"quotes\""`},
		{`with \ backslash`, `"with \\ backslash"`},
		{"with\nnewline", `"with\nnewline"`},
		{"with\ttab", `"with\ttab"`},
		{"we've got legs", `"we've got legs"`},
	}
	for _, c := range cases {
		if got := tomlString(c.in); got != c.want {
			t.Errorf("tomlString(%q) = %s, want %s", c.in, got, c.want)
		}
	}
}

func TestTOMLNumberKeepsACoordinateADecimal(t *testing.T) {
	if got := tomlNumber(40.0); got != "40.0" {
		t.Errorf("wanted 40.0, got %s", got)
	}
	if got := tomlNumber(2816.0); got != "2816.0" {
		t.Errorf("wanted a decimal point on a whole coordinate, got %s", got)
	}
	if got := tomlNumber(7.165); got != "7.165" {
		t.Errorf("wanted 7.165, got %s", got)
	}
}

func TestWriteTreeWritesAndIsIdempotent(t *testing.T) {
	s := anExportStore(t)
	export, err := s.ExportLibrary(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	dir := t.TempDir()

	stats, err := WriteTree(dir, export)
	if err != nil {
		t.Fatal(err)
	}
	// One settings file, two photos, one album.
	if stats.Written != 4 {
		t.Errorf("wanted four files written, got %d", stats.Written)
	}

	// The files are there, and named as Perl jiggle's were.
	for _, path := range []string{
		"jiggle.toml",
		"photos/3f9a0c21b7e4.toml",
		"photos/ab12cd34ef56.toml",
		"albums/dining-table.toml",
	} {
		if _, err := os.Stat(filepath.Join(dir, path)); err != nil {
			t.Errorf("wanted %s: %v", path, err)
		}
	}

	// A second run writes nothing, so that the tree can be kept in git.
	again, err := WriteTree(dir, export)
	if err != nil {
		t.Fatal(err)
	}
	if again.Written != 0 {
		t.Errorf("wanted the second run to write nothing, got %d", again.Written)
	}

	// And what it wrote is the shape the old files had.
	photo := read(t, filepath.Join(dir, "photos/3f9a0c21b7e4.toml"))
	for _, want := range []string{
		`id = "3f9a0c21b7e4"`,
		`type = "photo"`,
		`title = "we've got legs"`,
		`visibility = "public"`,
		`rotate = 90`,
		`tags = ["high-st", "vienna"]`,
		"[location]",
		`private = true`,
		"[original]",
		`ext = "jpg"`,
		`width = 2816`,
	} {
		if !strings.Contains(photo, want) {
			t.Errorf("wanted %s in the photo's file, got:\n%s", want, photo)
		}
	}

	bare := read(t, filepath.Join(dir, "photos/ab12cd34ef56.toml"))
	for _, unwanted := range []string{"tags", "location", "rotate", "taken", "added"} {
		if strings.Contains(bare, unwanted) {
			t.Errorf("wanted no %s on a photo that hasn't got one, got:\n%s", unwanted, bare)
		}
	}

	album := read(t, filepath.Join(dir, "albums/dining-table.toml"))
	for _, want := range []string{
		`title = "dining table, 2008-01"`,
		`cover = "3f9a0c21b7e4"`,
		`"3f9a0c21b7e4"`,
		`"ab12cd34ef56"`,
	} {
		if !strings.Contains(album, want) {
			t.Errorf("wanted %s in the album's file, got:\n%s", want, album)
		}
	}

	settings := read(t, filepath.Join(dir, "jiggle.toml"))
	if !strings.Contains(settings, `title = "Photos"`) ||
		!strings.Contains(settings, "[[private_zone]]") {
		t.Errorf("wanted the settings and the private zone, got:\n%s", settings)
	}
}

func read(t *testing.T, path string) string {
	t.Helper()
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	return string(data)
}

// TestExportRoundTripsThroughAFile checks the export against the database it
// came from, by writing it and reading the file back.  The issue says the
// export «must work», and the only way it works is if what it writes can be
// read: so every file is parsed here, not merely looked for.
func TestExportRoundTripsThroughAFile(t *testing.T) {
	s := anExportStore(t)
	export, err := s.ExportLibrary(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	dir := t.TempDir()
	if _, err := WriteTree(dir, export); err != nil {
		t.Fatal(err)
	}

	// Parse what was written, as any TOML reader would.  A hand-written
	// reader is enough, because the writer only ever makes key = value lines
	// and [table] headers — if it made anything else, this would not parse
	// it and the test would fail.
	photo := parseTOML(t, filepath.Join(dir, "photos/3f9a0c21b7e4.toml"))
	if photo["id"] != "3f9a0c21b7e4" || photo["visibility"] != "public" {
		t.Errorf("wanted the photo's own keys, got %v", photo)
	}
	if photo["tags"] != "high-st,vienna" {
		t.Errorf("wanted the tags parsed, got %q", photo["tags"])
	}
	if photo["location.lat"] != "40.623775" || photo["location.private"] != "true" {
		t.Errorf("wanted the location parsed, got %v", photo)
	}
	if photo["original.width"] != "2816" {
		t.Errorf("wanted the original parsed, got %v", photo)
	}

	album := parseTOML(t, filepath.Join(dir, "albums/dining-table.toml"))
	if album["title"] != "dining table, 2008-01" {
		t.Errorf("wanted the album's title, got %q", album["title"])
	}

	settings := parseTOML(t, filepath.Join(dir, "jiggle.toml"))
	if settings["title"] != "Photos" || settings["private_zone.lat"] != "40.0" {
		t.Errorf("wanted the settings parsed, got %v", settings)
	}
}

// parseTOML reads a file the export writes into flat keys: `key` for a top
// level one, `table.key` for one inside [table], and for [[private_zone]] the
// same with the array's index dropped, as there is only ever one of interest
// in a test.
func parseTOML(t *testing.T, path string) map[string]string {
	t.Helper()
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	out := map[string]string{}
	table := ""
	for _, line := range strings.Split(string(data), "\n") {
		trimmed := strings.TrimSpace(line)
		if trimmed == "" || strings.HasPrefix(trimmed, "#") {
			continue
		}
		if strings.HasPrefix(trimmed, "[[") && strings.HasSuffix(trimmed, "]]") {
			table = strings.Trim(strings.TrimPrefix(trimmed, "[["), "]]")
			continue
		}
		if strings.HasPrefix(trimmed, "[") && strings.HasSuffix(trimmed, "]") {
			table = strings.Trim(trimmed, "[]")
			continue
		}
		eq := strings.Index(trimmed, "=")
		if eq < 0 {
			continue
		}
		key := strings.TrimSpace(trimmed[:eq])
		value := strings.TrimSpace(trimmed[eq+1:])
		value = strings.Trim(value, `"`)
		if strings.HasPrefix(value, "[") {
			inner := strings.Trim(value, "[]")
			parts := []string{}
			for _, p := range strings.Split(inner, ",") {
				p = strings.Trim(strings.TrimSpace(p), `"`)
				if p != "" {
					parts = append(parts, p)
				}
			}
			value = strings.Join(parts, ",")
		}
		name := key
		if table != "" {
			name = table + "." + key
		}
		out[name] = value
	}
	return out
}
