package store

import (
	"context"
	"database/sql"
	"fmt"
	"sort"
	"strings"
)

// ExportedPhoto is what the database knows about one photo, in the shape the
// export writes.  It is a map, because the export's format is the one Perl
// jiggle's meta/ files used, and a map is what that is: keys in the order
// they are written, and nothing in it that a photo hasn't got.
type ExportedPhoto map[string]any

// ExportedAlbum is what the database knows about one album.
type ExportedAlbum struct {
	Slug        string
	Title       string
	Description string
	Created     string
	Cover       string
	FlickrID    string
	Photos      []string
}

// Export is everything the database knows, as the values a tree of files is
// written from: the site's own settings, every photo, and every album.
//
// The order of the photos is by id, and of the albums by slug, so that an
// export of the same database is the same bytes every time.  A person can
// read one, diff two, and keep it in git; that is what it is for.
type Export struct {
	Settings map[string]any
	Photos   []ExportedPhoto
	Albums   []ExportedAlbum
}

// ExportLibrary reads everything out of the database.  It reads only: no
// lock is taken beyond what a query takes, so it is safe beside a server.
func (s *Store) ExportLibrary(ctx context.Context) (Export, error) {
	var out Export

	settings, err := s.exportSettings(ctx)
	if err != nil {
		return out, err
	}
	out.Settings = settings

	photos, err := s.exportPhotos(ctx)
	if err != nil {
		return out, err
	}
	out.Photos = photos

	albums, err := s.exportAlbums(ctx)
	if err != nil {
		return out, err
	}
	out.Albums = albums

	return out, nil
}

func (s *Store) exportSettings(ctx context.Context) (map[string]any, error) {
	rows, err := s.DB.QueryContext(ctx, `SELECT name, value FROM setting ORDER BY name`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	settings := map[string]any{}
	for rows.Next() {
		var name, value string
		if err := rows.Scan(&name, &value); err != nil {
			return nil, err
		}
		settings[name] = value
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}

	zones, err := s.exportPrivateZones(ctx)
	if err != nil {
		return nil, err
	}
	if len(zones) > 0 {
		settings["private_zone"] = zones
	}
	return settings, nil
}

func (s *Store) exportPrivateZones(ctx context.Context) ([]map[string]any, error) {
	rows, err := s.DB.QueryContext(ctx, `SELECT lat, lon, radius FROM private_zone ORDER BY lat, lon`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var zones []map[string]any
	for rows.Next() {
		var lat, lon, radius float64
		if err := rows.Scan(&lat, &lon, &radius); err != nil {
			return nil, err
		}
		zones = append(zones, map[string]any{"lat": lat, "lon": lon, "radius": radius})
	}
	return zones, rows.Err()
}

// row is one photo as the database holds it, joined to its original's blob.
type row struct {
	id, kind, title, description, visibility, taken string
	added                                           sql.NullString
	flickrID, flickrUploaded, originalName          sql.NullString
	rotate                                          int
	lat, lon                                        sql.NullFloat64
	locationPrivate                                 bool
	width, height                                   sql.NullInt64
	duration                                        sql.NullFloat64
	blobID, blobPath, blobExt                       sql.NullString
	blobBytes                                       sql.NullInt64
	tags                                            []string
}

func (s *Store) exportPhotos(ctx context.Context) ([]ExportedPhoto, error) {
	rows, err := s.DB.QueryContext(ctx, `
		SELECT p.id, p.type, p.title, p.description, p.visibility,
		       coalesce(p.taken, ''), coalesce(p.added, ''),
		       coalesce(p.flickr_id, ''), coalesce(p.flickr_uploaded, ''),
		       coalesce(p.original_name, ''),
		       p.rotate, p.lat, p.lon, p.location_private,
		       p.width, p.height, p.duration,
		       b.id, b.path, b.ext, b.bytes
		  FROM photo p
		  LEFT JOIN blob b ON b.id = p.blob_id
		 ORDER BY p.id`)
	if err != nil {
		return nil, err
	}

	var ids []string
	byID := map[string]*row{}
	for rows.Next() {
		var r row
		if err := rows.Scan(&r.id, &r.kind, &r.title, &r.description, &r.visibility,
			&r.taken, &r.added, &r.flickrID, &r.flickrUploaded, &r.originalName,
			&r.rotate, &r.lat, &r.lon, &r.locationPrivate,
			&r.width, &r.height, &r.duration,
			&r.blobID, &r.blobPath, &r.blobExt, &r.blobBytes); err != nil {
			rows.Close()
			return nil, err
		}
		ids = append(ids, r.id)
		byID[r.id] = &r
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return nil, err
	}
	rows.Close()

	// Tags, in one query, because a photo has no order of its own and they
	// are read in order of name.
	tagRows, err := s.DB.QueryContext(ctx, `SELECT photo_id, tag FROM photo_tag ORDER BY photo_id, tag`)
	if err != nil {
		return nil, err
	}
	for tagRows.Next() {
		var id, tag string
		if err := tagRows.Scan(&id, &tag); err != nil {
			tagRows.Close()
			return nil, err
		}
		if r := byID[id]; r != nil {
			r.tags = append(r.tags, tag)
		}
	}
	if err := tagRows.Err(); err != nil {
		tagRows.Close()
		return nil, err
	}
	tagRows.Close()

	photos := make([]ExportedPhoto, 0, len(ids))
	for _, id := range ids {
		photos = append(photos, byID[id].photo())
	}
	return photos, nil
}

// photo is one photo as the export writes it.  A key it hasn't got is not
// written at all, as in Perl jiggle's files: `rotate = 0` is noise, and so is
// an empty `taken`.
func (r *row) photo() ExportedPhoto {
	p := ExportedPhoto{
		"id":         r.id,
		"type":       r.kind,
		"visibility": r.visibility,
	}
	set(&p, "title", r.title)
	set(&p, "description", r.description)
	set(&p, "taken", r.taken)
	set(&p, "added", stringOrAny(r.added))
	set(&p, "flickr_id", stringOrAny(r.flickrID))
	set(&p, "flickr_uploaded", stringOrAny(r.flickrUploaded))
	if r.rotate != 0 {
		p["rotate"] = r.rotate
	}
	if len(r.tags) > 0 {
		p["tags"] = r.tags
	}
	if r.lat.Valid && r.lon.Valid {
		location := map[string]any{"lat": r.lat.Float64, "lon": r.lon.Float64}
		if r.locationPrivate {
			location["private"] = true
		}
		p["location"] = location
	}

	// [original] holds facts about the file, which the database keeps in the
	// blob table.  A photo whose import has not finished has none.
	if r.blobID.Valid {
		original := map[string]any{
			"file":  stringOrAny(r.originalName),
			"ext":   stringOrAny(r.blobExt),
			"bytes": r.blobBytes.Int64,
		}
		if r.width.Valid {
			original["width"] = r.width.Int64
		}
		if r.height.Valid {
			original["height"] = r.height.Int64
		}
		if r.duration.Valid && r.duration.Float64 != 0 {
			original["duration"] = r.duration.Float64
		}
		p["original"] = original
	}
	return p
}

func set(p *ExportedPhoto, key string, value any) {
	if s, ok := value.(string); ok && s == "" {
		return
	}
	(*p)[key] = value
}

func stringOrAny(v sql.NullString) any {
	if !v.Valid {
		return ""
	}
	return v.String
}

func (s *Store) exportAlbums(ctx context.Context) ([]ExportedAlbum, error) {
	rows, err := s.DB.QueryContext(ctx, `
		SELECT a.slug, a.title, a.description, coalesce(a.created, ''),
		       coalesce(a.cover_photo_id, ''), coalesce(a.flickr_id, ''),
		       a.id
		  FROM album a
		 ORDER BY a.slug`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var albums []ExportedAlbum
	bySlug := map[string]*ExportedAlbum{}
	for rows.Next() {
		var a ExportedAlbum
		var id string
		if err := rows.Scan(&a.Slug, &a.Title, &a.Description, &a.Created,
			&a.Cover, &a.FlickrID, &id); err != nil {
			return nil, err
		}
		albums = append(albums, a)
		bySlug[a.Slug] = &albums[len(albums)-1]
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}

	// Membership is recorded only in album_photo, in its own order.
	memberRows, err := s.DB.QueryContext(ctx, `
		SELECT a.slug, ap.photo_id FROM album_photo ap
		  JOIN album a ON a.id = ap.album_id
		 ORDER BY a.slug, ap.position`)
	if err != nil {
		return nil, err
	}
	for memberRows.Next() {
		var slug, photoID string
		if err := memberRows.Scan(&slug, &photoID); err != nil {
			memberRows.Close()
			return nil, err
		}
		if a := bySlug[slug]; a != nil {
			a.Photos = append(a.Photos, photoID)
		}
	}
	if err := memberRows.Err(); err != nil {
		memberRows.Close()
		return nil, err
	}
	memberRows.Close()

	return albums, nil
}

// tomlString quotes a TOML basic string, escaping what it must.
func tomlString(s string) string {
	var b strings.Builder
	b.WriteByte('"')
	for _, r := range s {
		switch r {
		case '"':
			b.WriteByte('\\')
			b.WriteByte('"')
		case '\\':
			b.WriteByte('\\')
			b.WriteByte('\\')
		case '\n':
			b.WriteString(`\n`)
		case '\r':
			b.WriteString(`\r`)
		case '\t':
			b.WriteString(`\t`)
		default:
			if r < 0x20 {
				fmt.Fprintf(&b, `\u%04x`, r)
			} else {
				b.WriteRune(r)
			}
		}
	}
	b.WriteByte('"')
	return b.String()
}

// tomlValue is one value as TOML, for the top level of a file.
func tomlValue(v any) string {
	switch t := v.(type) {
	case string:
		return tomlString(t)
	case bool:
		if t {
			return "true"
		}
		return "false"
	case int:
		return fmt.Sprint(t)
	case int64:
		return fmt.Sprint(t)
	case float64:
		return tomlNumber(t)
	case []string:
		parts := make([]string, len(t))
		for i, s := range t {
			parts[i] = tomlString(s)
		}
		return "[" + strings.Join(parts, ", ") + "]"
	}
	return tomlString(fmt.Sprint(v))
}

// tomlNumber writes a number as TOML does: a whole one without a decimal
// point, and a coordinate with one, so that 40 is 40.0 and not 40.
func tomlNumber(f float64) string {
	s := fmt.Sprintf("%v", f)
	if !strings.ContainsAny(s, ".eE") {
		s += ".0"
	}
	return s
}

// SortedKeys is the keys of a map in order, which TOML wants: a map has no
// order, and a file that comes out differently every time is no use in git.
func SortedKeys(m map[string]any) []string {
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	return keys
}
