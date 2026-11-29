package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"log/slog"
	"maps"
	"net"
	"net/http"
	"os"
	"os/signal"
	"runtime/debug"
	"slices"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/rjbs/gizmo/tailnet"

	"github.com/rjbs/jiggle/internal/derive"
	"github.com/rjbs/jiggle/internal/server"
	"github.com/rjbs/jiggle/internal/store"
)

// listFlag collects a repeatable string flag.
type listFlag []string

func (l *listFlag) String() string     { return strings.Join(*l, ",") }
func (l *listFlag) Set(v string) error { *l = append(*l, v); return nil }

func runServe(ctx context.Context, args []string) error {
	fs := flag.NewFlagSet("serve", flag.ExitOnError)
	dbPath := fs.String("db", "", "the database")
	library := fs.String("library", "", "the library, where the originals and renditions are")
	listen := fs.String("listen", "localhost:8739", "the address to listen on in plain HTTP, with no authentication; empty for none")
	baseURL := fs.String("base-url", "", "the URL clients reach the server at, if not the request's own")
	tailnetName := fs.String("tailnet", "", "join the tailnet as a node of this name, such as jiggle")
	tailnetState := fs.String("tailnet-state", "", "the directory the tailnet node keeps its state in; never copy it to another machine")
	tailnetHTTP := fs.Bool("tailnet-http", false, "serve the tailnet in plain HTTP on port 80, not HTTPS on 443")
	tailnetVerbose := fs.Bool("tailnet-verbose", false, "log everything tsnet says")
	siteDir := fs.String("site", "", "build the site in this directory, and sync it, when a client asks; without it, the server does neither")
	record := fs.String("bunny-record", "", "with --site, Bunny's record of what's been uploaded (default bunny-uploaded.json, beside the site's manifest)")
	editorDir := fs.String("editor-dir", "", "serve the editor and the uploader from this copy of the repository's share directory, not the one built in")
	var allow listFlag
	fs.Var(&allow, "allow", "a tailnet login allowed in, like someone@github; repeatable, and needed with --tailnet")
	parse(fs, args, "db", "library")

	if *tailnetName != "" && (*tailnetState == "" || len(allow) == 0) {
		return errors.New("--tailnet needs --tailnet-state and at least one --allow")
	}
	if *tailnetName == "" && *listen == "" {
		return errors.New("with neither --listen nor --tailnet there is nothing to serve on")
	}

	ctx, stop := signal.NotifyContext(ctx, os.Interrupt, syscall.SIGTERM)
	defer stop()

	logger := slog.New(slog.NewTextHandler(os.Stderr, nil))
	logger.Info("starting", "version", version())

	tools, err := derive.Tools(ctx)
	for _, name := range slices.Sorted(maps.Keys(tools)) {
		logger.Info("using", "program", name, "version", tools[name])
	}
	if err != nil {
		return err
	}

	unlock, err := server.Lock(*library)
	if err != nil {
		return err
	}
	defer unlock()
	if n, err := server.Tidy(*library); err != nil {
		return fmt.Errorf("removing what a server left behind: %w", err)
	} else if n > 0 {
		logger.Info("removed what a server left behind", "files", n)
	}

	s, err := store.Open(*dbPath)
	if err != nil {
		return err
	}
	defer s.Close()

	srv, err := server.New(server.Config{
		Store: s, DBPath: *dbPath, Library: *library, BaseURL: *baseURL, EditorDir: *editorDir,
		Site: *siteDir, Record: *record,
		BunnyPassword: os.Getenv("BUNNY_STORAGE_PASSWORD"), BunnyAPIKey: os.Getenv("BUNNY_API_KEY"),
		Log: logger, Version: version(), Tools: tools,
	})
	if err != nil {
		return err
	}

	var background sync.WaitGroup
	background.Go(func() { srv.Watch(ctx) })
	background.Go(func() { srv.Work(ctx) })
	background.Go(func() { srv.Publish(ctx) })
	handler := endStreams(ctx, srv.Handler())

	// Each listener runs until it fails or the server is told to stop.  The
	// first failure stops the server, too.
	var servers []*http.Server
	failed := make(chan error, 2)
	serve := func(h http.Handler, ln net.Listener) {
		hs := &http.Server{Handler: h}
		servers = append(servers, hs)
		go func() {
			if err := hs.Serve(ln); !errors.Is(err, http.ErrServerClosed) {
				failed <- err
			}
		}()
	}

	if *listen != "" {
		ln, err := net.Listen("tcp", *listen)
		if err != nil {
			return err
		}
		logger.Info("serving", "db", *dbPath, "url", "http://"+*listen+"/")
		named, _, _ := net.SplitHostPort(*listen)
		srv.Guard().AllowHost(named)
		serve(handler, ln)
	}

	if *tailnetName != "" {
		node, err := tailnet.Start(ctx, tailnet.Config{Hostname: *tailnetName, Dir: *tailnetState, Logger: logger, Verbose: *tailnetVerbose})
		if err != nil {
			return fmt.Errorf("joining the tailnet: %w", err)
		}
		defer node.Close()
		ln, err := node.Listen(!*tailnetHTTP)
		if err != nil {
			return fmt.Errorf("listening on the tailnet: %w", err)
		}
		logger.Info("serving", "db", *dbPath, "url", node.URL(!*tailnetHTTP)+"/", "to", allow.String())
		srv.Guard().AllowHost(node.Names()...)
		serve(node.RequireLogin(allow, handler), ln)
	}

	var failure error
	select {
	case failure = <-failed:
		stop()
	case <-ctx.Done():
		logger.Info("stopping")
	}

	// Requests underway get a few seconds to finish.  An upload cut off
	// is sent again whole by the next ingest, and imports underway stop,
	// to be begun again by the next server.  A build stops, and the next
	// checks what it left; a sync stops after purging what it did, which
	// can take a while, so the unit allows for it.
	grace, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	for _, hs := range servers {
		if e := hs.Shutdown(grace); e != nil {
			hs.Close()
		}
	}
	background.Wait()
	logger.Info("stopped")
	return failure
}

// endStreams ends the event source's streams when ctx is done.  They're
// otherwise open as long as the client wants, so a server shutting down
// would wait out its grace period for them every time.
func endStreams(ctx context.Context, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/jmap/eventsource" {
			rctx, cancel := context.WithCancel(r.Context())
			defer cancel()
			defer context.AfterFunc(ctx, cancel)()
			r = r.WithContext(rctx)
		}
		next.ServeHTTP(w, r)
	})
}

// version is this program's version, as Go recorded it when it was built:
// a commit, if it was built from a repository, and whether it had changes
// not yet committed.
func version() string {
	info, ok := debug.ReadBuildInfo()
	if !ok {
		return "unknown"
	}
	var rev, when string
	modified := false
	for _, s := range info.Settings {
		switch s.Key {
		case "vcs.revision":
			rev = s.Value
		case "vcs.time":
			when = s.Value
		case "vcs.modified":
			modified = s.Value == "true"
		}
	}
	if rev == "" {
		return info.Main.Version
	}
	v := rev[:min(12, len(rev))] + " (" + when + ")"
	if modified {
		v += " with changes"
	}
	return v
}
