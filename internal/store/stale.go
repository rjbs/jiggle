package store

import (
	"context"
	"database/sql"
)

// StaleRendition is one of a photo's renditions that is not what the photo
// would make now.  Why is one of these, and not a boolean: a rendition can be
// stale for more than one reason at once, and the command that acts on them
// has to be able to say what it would do.
type StaleRendition struct {
	PhotoID string
	Name    string

	// Recorded is what the rendition says it was made from: the original
	// blob, the recipe version, and the extra turn.
	RecordedOriginal string
	RecordedVersion  string
	RecordedRotate   int

	// Wanted is the same, as the photo and the recipes ask for it now.  It
	// is empty where the rendition should not exist at all — a name no
	// recipe makes any more.
	WantedOriginal string
	WantedVersion  string
	WantedRotate   int

	// Reason says which of the three it is.
	Reason string
}

// Reasons a rendition is stale.
const (
	// StaleRecipe is a rendition made by an older version of the recipe
	// that still makes it.
	StaleRecipe = "recipe changed"
	// StaleOriginal is a rendition made from an original the photo is no
	// longer shown by.
	StaleOriginal = "original changed"
	// StaleRotate is a rendition made before the photo's rotate changed.
	StaleRotate = "rotation changed"
	// MissingRendition is a recipe's rendition the photo does not have.
	MissingRendition = "missing"
	// UnknownRendition is a rendition no recipe makes any more.
	UnknownRendition = "no recipe makes it"
)

// StaleRenditions returns every rendition of every photo that is not what the
// recipes would make of that photo now, and every rendition a recipe asks for
// and the photo does not have.
//
// want maps a photo's media type to the recipes that apply to it, and says
// what each one's version is and how many pixels it should be; the server
// works that out from derive.RecipesFor, so that this package does not have
// to know about recipes.  A photo whose type is not in want is left alone:
// its renditions are checked against nothing.
func (s *Store) StaleRenditions(ctx context.Context, want map[string][]Wanted) ([]StaleRendition, error) {
	rows, err := s.DB.QueryContext(ctx, `
		SELECT r.photo_id, r.name, r.original, r.version, r.rotate,
		       p.type, p.blob_id, p.rotate
		  FROM photo_rendition r
		  JOIN photo p ON p.id = r.photo_id
		 ORDER BY r.photo_id, r.name`,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	type photoState struct {
		mediaType string
		original  string
		rotate    int
		seen      map[string]bool
	}
	photos := map[string]*photoState{}
	var order []string
	var found []StaleRendition

	for rows.Next() {
		var (
			photoID, name, original, version string
			rotate                           int
			mediaType                        string
			blobID                           sql.NullString
			photoRotate                      int
		)
		if err := rows.Scan(&photoID, &name, &original, &version, &rotate,
			&mediaType, &blobID, &photoRotate); err != nil {
			return nil, err
		}
		state := photos[photoID]
		if state == nil {
			state = &photoState{mediaType: mediaType, original: blobID.String,
				rotate: photoRotate, seen: map[string]bool{}}
			photos[photoID] = state
			order = append(order, photoID)
		}
		state.seen[name] = true

		wanted, ok := wantedFor(want, mediaType, name)
		if !ok {
			found = append(found, StaleRendition{
				PhotoID: photoID, Name: name,
				RecordedOriginal: original, RecordedVersion: version, RecordedRotate: rotate,
				Reason: UnknownRendition,
			})
			continue
		}
		if version != wanted.Version || original != blobID.String || rotate != photoRotate {
			found = append(found, StaleRendition{
				PhotoID: photoID, Name: name,
				RecordedOriginal: original, RecordedVersion: version, RecordedRotate: rotate,
				WantedOriginal: blobID.String, WantedVersion: wanted.Version, WantedRotate: photoRotate,
				Reason: reasonFor(version, wanted.Version, original, blobID.String, rotate, photoRotate),
			})
		}
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}

	// The renditions a recipe asks for and the photo does not have.
	for _, photoID := range order {
		state := photos[photoID]
		for _, w := range want[state.mediaType] {
			if state.seen[w.Name] {
				continue
			}
			found = append(found, StaleRendition{
				PhotoID: photoID, Name: w.Name,
				WantedOriginal: state.original, WantedVersion: w.Version, WantedRotate: state.rotate,
				Reason: MissingRendition,
			})
		}
	}
	return found, nil
}

// Wanted is what one recipe asks of a photo: the rendition's name, and the
// version of everything that goes into it.
type Wanted struct {
	Name    string
	Version string
}

func wantedFor(want map[string][]Wanted, mediaType, name string) (Wanted, bool) {
	for _, w := range want[mediaType] {
		if w.Name == name {
			return w, true
		}
	}
	return Wanted{}, false
}

// reasonFor names the first thing that differs, in the order a person would
// notice them.
func reasonFor(recordedVersion, wantedVersion, recordedOriginal, wantedOriginal string, recordedRotate, wantedRotate int) string {
	switch {
	case recordedOriginal != wantedOriginal:
		return StaleOriginal
	case recordedRotate != wantedRotate:
		return StaleRotate
	case recordedVersion != wantedVersion:
		return StaleRecipe
	}
	return StaleRecipe
}

// AskForRemake asks a photo to make its renditions again, by setting its
// importBlobId to the blob its own original already is.  That is how a remake
// is asked for elsewhere in jiggle: the import reads the original again and
// makes every rendition of it, and the new set replaces the old one in one
// transaction, so the site goes on publishing the old set until then.
//
// It reports whether it did anything: a photo whose import is already under
// way, or one with no original, is left alone.
func (s *Store) AskForRemake(ctx context.Context, photoID string) (bool, error) {
	res, err := s.DB.ExecContext(ctx, `
		UPDATE photo SET import_blob_id = blob_id
		 WHERE id = ? AND blob_id IS NOT NULL AND import_blob_id IS NULL`,
		photoID)
	if err != nil {
		return false, err
	}
	n, err := res.RowsAffected()
	if err != nil {
		return false, err
	}
	return n > 0, nil
}
