// Package share holds the files the site is published with, its
// stylesheet and scripts, and the files of the server's own pages.
package share

import "embed"

// Static is the directory static, whose files are published under /static/.
// Files whose names begin with a dot or an underscore are left out.
//
//go:embed static
var Static embed.FS

// Pages holds the pages that the server serves, each with its scripts and
// stylesheet: the editor, in the directory editor, and the uploader, in
// upload.
//
//go:embed editor upload
var Pages embed.FS
