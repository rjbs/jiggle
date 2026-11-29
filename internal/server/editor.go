package server

import (
	"io/fs"
	"net/http"
	"os"

	"github.com/rjbs/jiggle/share"
)

// pageFiles are the files of the server's pages, the editor and the
// uploader, by the path each is served at, as paths in share.Pages.  The
// pages themselves are served at /editor/ and /upload/.  The uploader uses
// the editor's JMAP client.
var pageFiles = map[string]string{
	"/editor/{$}":        "editor/index.html",
	"/editor/editor.css": "editor/editor.css",
	"/editor/editor.mjs": "editor/editor.mjs",
	"/editor/jmap.mjs":   "editor/jmap.mjs",
	"/editor/model.mjs":  "editor/model.mjs",
	"/upload/{$}":        "upload/index.html",
	"/upload/upload.css": "upload/upload.css",
	"/upload/upload.mjs": "upload/upload.mjs",
	"/upload/model.mjs":  "upload/model.mjs",
}

// withEditor serves the editor's and the uploader's pages and their files,
// and the landing page at /, and gives every other request to next.  The
// editor and the uploader are JMAP clients like any other: their pages have
// nothing in them but what they get from the API.
//
// The files are the ones built into the program, or, with an EditorDir,
// the ones in that copy of the share directory, read on every request, so
// that the pages can be worked on without building the server again.
func (s *Server) withEditor(next http.Handler) http.Handler {
	var files fs.FS = share.Pages
	if s.cfg.EditorDir != "" {
		files = os.DirFS(s.cfg.EditorDir)
	}
	mux := http.NewServeMux()
	for pattern, name := range pageFiles {
		mux.HandleFunc("GET "+pattern, func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Cache-Control", "no-cache")
			http.ServeFileFS(w, r, files, name)
		})
	}
	// The editor was once at /, and ingest gave its URL as /?q=pending.
	// -- claude, 2026-11-29
	mux.HandleFunc("GET /{$}", func(w http.ResponseWriter, r *http.Request) {
		if r.URL.RawQuery != "" {
			http.Redirect(w, r, "/editor/?"+r.URL.RawQuery, http.StatusMovedPermanently)
			return
		}
		s.serveLanding(w, r)
	})
	mux.Handle("/", next)
	return mux
}
