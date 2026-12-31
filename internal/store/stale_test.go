package store

import (
	"context"
	"slices"
	"testing"
)

// wantedForAStaleTest is what the recipes ask of a photo, in the shape
// StaleRenditions takes: names and versions, and nothing about pixels.
func wantedForAStaleTest() map[string][]Wanted {
	return map[string][]Wanted{
		"photo": {
			{Name: "h480.webp", Version: "1"},
			{Name: "500.webp", Version: "1"},
			{Name: "1024.webp", Version: "1"},
			{Name: "og.jpg", Version: "1"},
		},
	}
}

// aStaleStore makes one photo with all four of its renditions up to date, so
// that a test can break one thing and see only that thing reported.
func aStaleStore(t *testing.T) *Store {
	t.Helper()
	s := newStore(t)
	run(t, s, `INSERT INTO blob (id, bytes, ext, path) VALUES ('O1', 2, '', 'O1')`)
	run(t, s, `INSERT INTO photo (id, type, visibility, blob_id, created_modseq, modseq)
		VALUES ('p1', 'photo', 'public', 'O1', 1, 1)`)
	for _, name := range []string{"h480.webp", "500.webp", "1024.webp", "og.jpg"} {
		run(t, s, `INSERT INTO blob (id, bytes, ext, path) VALUES (?, 2, '', ?)`, "R"+name, "R"+name)
		run(t, s, `INSERT INTO photo_rendition VALUES ('p1', ?, ?, 'O1', '1', 0, 1, 1)`, name, "R"+name)
	}
	return s
}

func reasons(t *testing.T, found []StaleRendition) []string {
	t.Helper()
	var out []string
	for _, f := range found {
		out = append(out, f.PhotoID+"/"+f.Name+": "+f.Reason)
	}
	slices.Sort(out)
	return out
}

func TestStaleRenditionsFindsNothingWhenAllIsWell(t *testing.T) {
	s := aStaleStore(t)
	found, err := s.StaleRenditions(context.Background(), wantedForAStaleTest())
	if err != nil {
		t.Fatal(err)
	}
	if len(found) != 0 {
		t.Errorf("wanted nothing stale, got %v", reasons(t, found))
	}
}

func TestStaleRenditionsFindsAChangedRecipe(t *testing.T) {
	s := aStaleStore(t)
	run(t, s, `UPDATE photo_rendition SET version = '2' WHERE name = '1024.webp'`)

	want := wantedForAStaleTest()
	for i := range want["photo"] {
		if want["photo"][i].Name == "1024.webp" {
			want["photo"][i].Version = "3"
		}
	}
	found, err := s.StaleRenditions(context.Background(), want)
	if err != nil {
		t.Fatal(err)
	}
	got := reasons(t, found)
	if len(got) != 1 || got[0] != "p1/1024.webp: recipe changed" {
		t.Errorf("wanted only p1/1024.webp reported as recipe changed, got %v", got)
	}
	if found[0].RecordedVersion != "2" || found[0].WantedVersion != "3" {
		t.Errorf("wanted the recorded and wanted versions reported, got %q and %q",
			found[0].RecordedVersion, found[0].WantedVersion)
	}
}

func TestStaleRenditionsFindsAChangedOriginal(t *testing.T) {
	s := aStaleStore(t)
	run(t, s, `INSERT INTO blob (id, bytes, ext, path) VALUES ('O2', 2, '', 'O2')`)
	run(t, s, `UPDATE photo SET blob_id = 'O2' WHERE id = 'p1'`)

	found, err := s.StaleRenditions(context.Background(), wantedForAStaleTest())
	if err != nil {
		t.Fatal(err)
	}
	got := reasons(t, found)
	if len(got) != 4 {
		t.Fatalf("wanted all four renditions stale, got %v", got)
	}
	for _, f := range found {
		if f.Reason != StaleOriginal {
			t.Errorf("%s: wanted original changed, got %q", f.Name, f.Reason)
		}
		if f.RecordedOriginal != "O1" || f.WantedOriginal != "O2" {
			t.Errorf("%s: wanted O1 → O2 reported, got %q → %q", f.Name, f.RecordedOriginal, f.WantedOriginal)
		}
	}
}

func TestStaleRenditionsFindsAChangedRotation(t *testing.T) {
	s := aStaleStore(t)
	run(t, s, `UPDATE photo SET rotate = 90 WHERE id = 'p1'`)

	found, err := s.StaleRenditions(context.Background(), wantedForAStaleTest())
	if err != nil {
		t.Fatal(err)
	}
	if len(found) != 4 {
		t.Fatalf("wanted all four stale, got %v", reasons(t, found))
	}
	for _, f := range found {
		if f.Reason != StaleRotate {
			t.Errorf("%s: wanted rotation changed, got %q", f.Name, f.Reason)
		}
		if f.RecordedRotate != 0 || f.WantedRotate != 90 {
			t.Errorf("%s: wanted 0 → 90 reported, got %d → %d", f.Name, f.RecordedRotate, f.WantedRotate)
		}
	}
}

func TestStaleRenditionsFindsAMissingRendition(t *testing.T) {
	s := aStaleStore(t)
	run(t, s, `DELETE FROM photo_rendition WHERE name = 'og.jpg'`)

	found, err := s.StaleRenditions(context.Background(), wantedForAStaleTest())
	if err != nil {
		t.Fatal(err)
	}
	got := reasons(t, found)
	if len(got) != 1 || got[0] != "p1/og.jpg: missing" {
		t.Errorf("wanted only p1/og.jpg reported as missing, got %v", got)
	}
	if found[0].WantedOriginal != "O1" {
		t.Errorf("wanted the photo's own original as what to make it from, got %q", found[0].WantedOriginal)
	}
}

func TestStaleRenditionsFindsARenditionNoRecipeMakes(t *testing.T) {
	s := aStaleStore(t)
	run(t, s, `INSERT INTO blob (id, bytes, ext, path) VALUES ('R9', 2, '', 'R9')`)
	run(t, s, `INSERT INTO photo_rendition VALUES ('p1', '2048.webp', 'R9', 'O1', '1', 0, 1, 1)`)

	found, err := s.StaleRenditions(context.Background(), wantedForAStaleTest())
	if err != nil {
		t.Fatal(err)
	}
	got := reasons(t, found)
	if len(got) != 1 || got[0] != "p1/2048.webp: no recipe makes it" {
		t.Errorf("wanted only p1/2048.webp reported as unmade, got %v", got)
	}
}

func TestStaleRenditionsReportsEverythingAtOnce(t *testing.T) {
	s := aStaleStore(t)
	// Three different faults on one photo: a changed version, a missing
	// rendition, and a rendition no recipe makes.  A photo can be stale for
	// more than one reason, and the command that acts on this has to see all
	// of them.
	run(t, s, `UPDATE photo_rendition SET version = '9' WHERE name = '1024.webp'`)
	run(t, s, `DELETE FROM photo_rendition WHERE name = 'og.jpg'`)
	run(t, s, `INSERT INTO blob (id, bytes, ext, path) VALUES ('R9', 2, '', 'R9')`)
	run(t, s, `INSERT INTO photo_rendition VALUES ('p1', '2048.webp', 'R9', 'O1', '1', 0, 1, 1)`)

	found, err := s.StaleRenditions(context.Background(), wantedForAStaleTest())
	if err != nil {
		t.Fatal(err)
	}
	got := reasons(t, found)
	want := []string{
		"p1/1024.webp: recipe changed",
		"p1/2048.webp: no recipe makes it",
		"p1/og.jpg: missing",
	}
	if !slices.Equal(got, want) {
		t.Errorf("wanted %v, got %v", want, got)
	}
}

func TestStaleRenditionsLeavesAtypeItKnowsNothingAbout(t *testing.T) {
	s := aStaleStore(t)
	run(t, s, `INSERT INTO blob (id, bytes, ext, path) VALUES ('O3', 2, '', 'O3')`)
	run(t, s, `INSERT INTO photo (id, type, visibility, blob_id, created_modseq, modseq)
		VALUES ('v1', 'video', 'public', 'O3', 1, 1)`)
	run(t, s, `INSERT INTO blob (id, bytes, ext, path) VALUES ('RV', 2, '', 'RV')`)
	run(t, s, `INSERT INTO photo_rendition VALUES ('v1', 'video.mp4', 'RV', 'O3', '1', 0, 1, 1)`)

	found, err := s.StaleRenditions(context.Background(), wantedForAStaleTest())
	if err != nil {
		t.Fatal(err)
	}
	// No recipe was given for video, so video.mp4 is a rendition nothing
	// asks for — which is what it is reported as.  The photo's own
	// rendition is otherwise untouched: no recipe means no comparison,
	// rather than a comparison against nothing.
	got := reasons(t, found)
	if len(got) != 1 || got[0] != "v1/video.mp4: no recipe makes it" {
		t.Errorf("wanted only v1/video.mp4 reported as unmade, got %v", got)
	}
}

func TestAskForRemake(t *testing.T) {
	s := aStaleStore(t)

	did, err := s.AskForRemake(context.Background(), "p1")
	if err != nil {
		t.Fatal(err)
	}
	if !did {
		t.Error("wanted the photo to be asked for a remake")
	}
	var importBlob string
	if err := s.DB.QueryRow(`SELECT import_blob_id FROM photo WHERE id = 'p1'`).Scan(&importBlob); err != nil {
		t.Fatal(err)
	}
	if importBlob != "O1" {
		t.Errorf("wanted the photo's own original asked for, got %q", importBlob)
	}

	// Asking again does nothing: the import is already there.
	did, err = s.AskForRemake(context.Background(), "p1")
	if err != nil {
		t.Fatal(err)
	}
	if did {
		t.Error("wanted a second ask to do nothing")
	}

	// A photo with no original cannot be asked, because there is nothing to
	// read again.
	run(t, s, `INSERT INTO blob (id, bytes, ext, path) VALUES ('O2', 2, '', 'O2')`)
	run(t, s, `INSERT INTO photo (id, type, visibility, import_blob_id, created_modseq, modseq)
		VALUES ('p2', 'photo', 'public', 'O2', 1, 1)`)
	did, err = s.AskForRemake(context.Background(), "p2")
	if err != nil {
		t.Fatal(err)
	}
	if did {
		t.Error("wanted a photo with no original to be left alone")
	}

	// And a photo that is not there is not an error.
	did, err = s.AskForRemake(context.Background(), "nope")
	if err != nil {
		t.Fatal(err)
	}
	if did {
		t.Error("wanted an unknown photo to be left alone")
	}
}
