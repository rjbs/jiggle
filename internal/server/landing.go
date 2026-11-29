package server

import (
	_ "embed"
	"html/template"
	"maps"
	"net/http"
	"slices"
	"time"
)

//go:embed landing.html
var landingSource string

var landingPage = template.Must(template.New("landing").Funcs(template.FuncMap{
	"when": func(t any) string {
		switch t := t.(type) {
		case time.Time:
			return t.Format("2006-01-02 15:04:05")
		case *time.Time:
			if t != nil {
				return t.Format("2006-01-02 15:04:05")
			}
		}
		return ""
	},
	"tail": func(n int, lines []string) []string { return lines[max(0, len(lines)-n):] },
}).Parse(landingSource))

// landing is what the landing page shows: the state of the library, and of
// the server.  It's the server's own page, not a JMAP client like the
// editor, because some of what it shows is nothing the API says.
type landing struct {
	Title   string
	SiteURL string

	// Photos is how many photos have each visibility.
	Photos    map[string]int
	Albums    int
	LastAdded string

	// Importing is how many imports are underway, and Failed how many
	// have failed and are waiting to be dealt with.
	Importing int
	Failed    int

	Version string
	Started time.Time
	Uptime  time.Duration
	Tools   []tool

	// Publishing is whether the server builds and syncs the site, and
	// Site is how that's going.  AccountID is for the page's buttons,
	// which start jobs by JMAP.
	Publishing bool
	Site       Site
	AccountID  string
}

type tool struct{ Name, Version string }

func (s *Server) serveLanding(w http.ResponseWriter, r *http.Request) {
	l, err := s.landing(r)
	if err != nil {
		s.cfg.Log.Error("making the landing page", "error", err)
		http.Error(w, "the landing page could not be made", http.StatusInternalServerError)
		return
	}
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-cache")
	if err := landingPage.Execute(w, l); err != nil {
		s.cfg.Log.Error("writing the landing page", "error", err)
	}
}

func (s *Server) landing(r *http.Request) (*landing, error) {
	ctx := r.Context()
	db := s.store.DB
	l := &landing{
		Photos:  map[string]int{},
		Version: s.cfg.Version,
		Started: s.started,
		Uptime:  s.cfg.Now().Sub(s.started).Round(time.Second),

		Publishing: s.cfg.Site != "",
		AccountID:  s.cfg.AccountID,
	}
	l.Site, _ = s.pub.snapshot()
	for _, name := range slices.Sorted(maps.Keys(s.cfg.Tools)) {
		l.Tools = append(l.Tools, tool{name, s.cfg.Tools[name]})
	}

	settings := map[string]*string{"title": &l.Title, "base_url": &l.SiteURL}
	rows, err := db.QueryContext(ctx, `SELECT name, value FROM setting WHERE name IN ('title', 'base_url')`)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var name, value string
		if err := rows.Scan(&name, &value); err != nil {
			rows.Close()
			return nil, err
		}
		*settings[name] = value
	}
	if err := rows.Close(); err != nil {
		return nil, err
	}

	rows, err = db.QueryContext(ctx, `SELECT visibility, count(*) FROM photo GROUP BY visibility`)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var visibility string
		var n int
		if err := rows.Scan(&visibility, &n); err != nil {
			rows.Close()
			return nil, err
		}
		l.Photos[visibility] = n
	}
	if err := rows.Close(); err != nil {
		return nil, err
	}

	err = db.QueryRowContext(ctx, `
		SELECT
		  (SELECT count(*) FROM album),
		  (SELECT coalesce(max(added), '') FROM photo),
		  (SELECT count(*) FROM photo WHERE import_blob_id IS NOT NULL AND import_error IS NULL),
		  (SELECT count(*) FROM photo WHERE import_error IS NOT NULL)`,
	).Scan(&l.Albums, &l.LastAdded, &l.Importing, &l.Failed)
	if err != nil {
		return nil, err
	}
	return l, nil
}
