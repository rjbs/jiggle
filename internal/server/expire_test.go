package server

import (
	"context"
	"slices"
	"testing"
	"time"

	"github.com/rjbs/gizmo/jmaptest"
)

// ages makes every blob one that was last used forty days ago.
func (f *fixture) ages() {
	f.t.Helper()
	f.exec(`UPDATE blob SET last_used = strftime('%Y-%m-%dT%H:%M:%SZ', 'now', '-40 days')`)
}

// expire removes the blobs that haven't been used for thirty days, and
// returns the ids of those that went.
func (f *fixture) expire() []string {
	f.t.Helper()
	ctx, since := context.Background(), time.Now().AddDate(0, 0, -30)
	unused, err := f.s.UnusedBlobs(ctx)
	if err != nil {
		f.t.Fatal(err)
	}
	gone := []string{}
	for _, b := range unused {
		removed, err := f.s.ExpireBlob(ctx, f.dir, b.ID, since)
		if err != nil {
			f.t.Fatalf("expiring %s: %v", b.ID, err)
		}
		if removed {
			gone = append(gone, b.ID)
		}
	}
	slices.Sort(gone)
	return gone
}

// blobsOf gives the ids of a photo's blobs: its original and renditions.
func blobsOf(photo map[string]any) []string {
	ids := []string{photo["blobId"].(string)}
	for _, r := range photo["renditions"].(map[string]any) {
		ids = append(ids, r.(map[string]any)["blobId"].(string))
	}
	slices.Sort(ids)
	return slices.Compact(ids)
}

// downloads checks the status of a download of each blob.
func (f *fixture) downloads(desc string, ids []string, status int) {
	f.t.Helper()
	for _, id := range ids {
		if dl := f.Download(id, "file", ""); dl.Status != status {
			f.t.Errorf("%s: downloading %s: status %d, want %d", desc, id, dl.Status, status)
		}
	}
}

func TestExpireADestroyedPhoto(t *testing.T) {
	f := newFixture(t)
	f.work()
	data := jpeg(t, "600", "400")
	kept := f.settled(f.imported(jpeg(t, "500", "300"), `{}`))
	doomed := f.settled(f.imported(data, `{}`))
	id, blobs := doomed["id"].(string), blobsOf(doomed)

	f.ages()
	is(t, "expired while both are in use", f.expire(), `[]`)

	f.set("Photo", jmaptest.Args{"destroy": []string{id}}).AssertNoErrors()
	is(t, "expired just after one is destroyed", f.expire(), `[]`)
	f.downloads("just destroyed", blobs, 200)

	f.ages()
	is(t, "expired when it's long destroyed", f.expire(), jsonOf(blobs))
	f.downloads("long destroyed", blobs, 404)
	f.downloads("the photo not destroyed", blobsOf(kept), 200)

	again := f.settled(f.imported(data, `{}`))
	is(t, "the import of the same file again", again["importJob"], `null`)
	f.downloads("imported again", blobsOf(again), 200)
}

func TestUploadingAgainPutsOffExpiry(t *testing.T) {
	f := newFixture(t)
	f.upload([]byte("one"))
	stale := f.upload([]byte("two"))
	f.ages()
	f.upload([]byte("one"))
	is(t, "expired", f.expire(), `["`+stale+`"]`)
}
