package store

import (
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

// WriteTree writes an export as a tree of TOML files, in the shape Perl
// jiggle's library had: one file per photo under `photos/`, one per album
// under `albums/`, and the site's own settings in `jiggle.toml`.
//
// A file is written only when its bytes differ from what is there, so that
// running the export twice changes nothing and a person can keep the tree in
// git.  Files that the export no longer has are left alone: the tree is
// written into, not made fresh, because a library may well have files in it
// that the database never heard of.
type TreeStats struct {
	Written   int
	Unchanged int
}

// WriteTree writes `export` under `dir`, and says what it wrote.
func WriteTree(dir string, export Export) (TreeStats, error) {
	var stats TreeStats
	if err := os.MkdirAll(filepath.Join(dir, "photos"), 0o755); err != nil {
		return stats, err
	}
	if err := os.MkdirAll(filepath.Join(dir, "albums"), 0o755); err != nil {
		return stats, err
	}

	settings, err := settingsTOML(export.Settings)
	if err != nil {
		return stats, err
	}
	wrote, err := writeIfChanged(filepath.Join(dir, "jiggle.toml"), settings)
	if err != nil {
		return stats, err
	}
	stats.Written += wrote

	for _, photo := range export.Photos {
		id, _ := photo["id"].(string)
		if id == "" {
			continue
		}
		text, err := photoTOML(photo)
		if err != nil {
			return stats, err
		}
		wrote, err := writeIfChanged(filepath.Join(dir, "photos", id+".toml"), text)
		if err != nil {
			return stats, err
		}
		stats.Written += wrote
	}

	for _, album := range export.Albums {
		text, err := albumTOML(album)
		if err != nil {
			return stats, err
		}
		wrote, err := writeIfChanged(filepath.Join(dir, "albums", album.Slug+".toml"), text)
		if err != nil {
			return stats, err
		}
		stats.Written += wrote
	}

	return stats, nil
}

// writeIfChanged writes text to path unless the file already holds exactly
// it, and reports whether it wrote.
func writeIfChanged(path, text string) (int, error) {
	if existing, err := os.ReadFile(path); err == nil && string(existing) == text {
		return 0, nil
	}
	if err := os.WriteFile(path, []byte(text), 0o644); err != nil {
		return 0, err
	}
	return 1, nil
}

func settingsTOML(settings map[string]any) (string, error) {
	var b strings.Builder
	b.WriteString("# jiggle's library, exported.  Read by nothing; written by\n")
	b.WriteString("# `jiggle export`, and meant for a person or another program.\n\n")

	keys := SortedKeys(settings)
	for _, key := range keys {
		if key == "private_zone" {
			continue
		}
		value := tomlValue(settings[key])
		fmt.Fprintf(&b, "%s = %s\n", key, value)
	}

	if zones, ok := settings["private_zone"].([]map[string]any); ok {
		for _, zone := range zones {
			b.WriteString("\n[[private_zone]]\n")
			for _, key := range SortedKeys(zone) {
				value := tomlValue(zone[key])
				fmt.Fprintf(&b, "%s = %s\n", key, value)
			}
		}
	}
	return b.String(), nil
}

// photoTOML writes one photo.  The key order is the order Perl jiggle's
// files used, so that an old meta/ file and an exported one read alike.
func photoTOML(p ExportedPhoto) (string, error) {
	var b strings.Builder
	for _, key := range []string{"id", "type", "title", "description", "taken",
		"added", "flickr_id", "flickr_uploaded", "visibility", "rotate", "tags"} {
		value, has := p[key]
		if !has {
			continue
		}
		text := tomlValue(value)
		fmt.Fprintf(&b, "%s = %s\n", key, text)
	}

	if location, ok := p["location"].(map[string]any); ok {
		b.WriteString("\n[location]\n")
		for _, key := range SortedKeys(location) {
			text := tomlValue(location[key])
			fmt.Fprintf(&b, "%s = %s\n", key, text)
		}
	}

	if original, ok := p["original"].(map[string]any); ok {
		b.WriteString("\n[original]\n")
		// `file` is the original's name when it was ingested, and a photo
		// imported before that was recorded has none.  An empty key is
		// noise, so it is left out, as everywhere else here.
		for _, key := range SortedKeys(original) {
			if key == "file" {
				if name, _ := original[key].(string); name == "" {
					continue
				}
			}
			text := tomlValue(original[key])
			fmt.Fprintf(&b, "%s = %s\n", key, text)
		}
	}
	return b.String(), nil
}

func albumTOML(a ExportedAlbum) (string, error) {
	var b strings.Builder
	fmt.Fprintf(&b, "title = %s\n", tomlString(a.Title))
	if a.Description != "" {
		fmt.Fprintf(&b, "description = %s\n", tomlString(a.Description))
	}
	if a.Created != "" {
		fmt.Fprintf(&b, "created = %s\n", tomlString(a.Created))
	}
	if a.Cover != "" {
		fmt.Fprintf(&b, "cover = %s\n", tomlString(a.Cover))
	}
	if a.FlickrID != "" {
		fmt.Fprintf(&b, "flickr_id = %s\n", tomlString(a.FlickrID))
	}
	if len(a.Photos) > 0 {
		parts := make([]string, len(a.Photos))
		for i, id := range a.Photos {
			parts[i] = tomlString(id)
		}
		b.WriteString("photos = [\n  " + strings.Join(parts, ",\n  ") + ",\n]\n")
	}
	return b.String(), nil
}

// ensure sort is used even if SortedKeys moves
var _ = sort.Strings
