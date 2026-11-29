package server

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"strconv"
	"sync"
	"time"

	"github.com/rjbs/gizmo/jmap"

	"github.com/rjbs/jiggle/internal/publish"
	"github.com/rjbs/jiggle/internal/site"
)

// The server builds the site and syncs it, when a client asks, by Site/build
// and Site/sync, one job at a time, in Publish's goroutine; see doc/types.md.
//
// After every build and sync, it does a dry run of a sync, which is the
// plan: what a sync would upload and delete.  That's the last look at a
// build before it's public, now that the site is built where no one can
// look at it.  -- claude, 2026-11-29

// jobLogLines is how many lines of its log a job keeps.
const jobLogLines = 200

// A Job is a build or a sync, under way or done.
type Job struct {
	Kind     string     `json:"kind"`
	DryRun   bool       `json:"dryRun,omitempty"`
	Started  time.Time  `json:"started"`
	Finished *time.Time `json:"finished"`
	Error    *string    `json:"error"`
	Log      []string   `json:"log"`
}

// A Plan is what a sync would do now, by a dry run.
type Plan struct {
	Made     time.Time `json:"made"`
	Target   string    `json:"target"`
	Upload   int       `json:"upload"`
	Delete   int       `json:"delete"`
	Unpurged int       `json:"unpurged"`
	Error    *string   `json:"error"`
}

// A Site is the one object of the Site type: how building and syncing are
// going.  Last is the job last finished, of any kind, a dry run included.
type Site struct {
	ID        string `json:"id"`
	Running   *Job   `json:"running"`
	Last      *Job   `json:"last"`
	LastBuild *Job   `json:"lastBuild"`
	LastSync  *Job   `json:"lastSync"`
	Plan      *Plan  `json:"plan"`
}

type publisher struct {
	mu        sync.Mutex
	state     int
	running   *Job
	last      *Job
	lastBuild *Job
	lastSync  *Job
	plan      *Plan

	// jobs is how a job is handed to Publish's goroutine, which is
	// taking them while active.  It holds one: the one running is
	// the only one there can be.
	jobs   chan *Job
	active bool
}

func (p *publisher) changed() { p.state++ }

// snapshot is the Site, as it stands, with copies of its jobs.
func (p *publisher) snapshot() (Site, string) {
	p.mu.Lock()
	defer p.mu.Unlock()
	cp := func(j *Job) *Job {
		if j == nil {
			return nil
		}
		c := *j
		c.Log = append([]string{}, j.Log...)
		return &c
	}
	var plan *Plan
	if p.plan != nil {
		c := *p.plan
		plan = &c
	}
	return Site{
			ID: "site", Running: cp(p.running), Last: cp(p.last),
			LastBuild: cp(p.lastBuild), LastSync: cp(p.lastSync), Plan: plan,
		},
		strconv.Itoa(p.state)
}

// logf adds a line to a job's log, and to the server's.
func (s *Server) logf(j *Job, format string, args ...any) {
	line := fmt.Sprintf(format, args...)
	s.cfg.Log.Info(line, "job", j.Kind)
	p := &s.pub
	p.mu.Lock()
	defer p.mu.Unlock()
	j.Log = append(j.Log, s.cfg.Now().Format("[15:04:05] ")+line)
	if over := len(j.Log) - jobLogLines; over > 0 {
		j.Log = j.Log[over:]
	}
	p.changed()
}

// lines is an io.Writer that gives each line written to it to a job's log,
// for rsync's output.  Closing it waits for the last line to be logged.
type lines struct {
	*io.PipeWriter
	done chan struct{}
}

func (l lines) Close() error {
	err := l.PipeWriter.Close()
	<-l.done
	return err
}

func (s *Server) lines(j *Job) lines {
	r, w := io.Pipe()
	l := lines{w, make(chan struct{})}
	go func() {
		defer close(l.done)
		scan := bufio.NewScanner(r)
		for scan.Scan() {
			s.logf(j, "%s", scan.Text())
		}
		io.Copy(io.Discard, r)
	}()
	return l
}

// Publish does the builds and syncs that clients ask for, one at a time,
// until ctx is done, and then returns, once the job under way has stopped.
// A build stopped partway leaves its site for the next to check; a sync
// stopped partway purges what it did first.  As it starts, it makes a plan.
func (s *Server) Publish(ctx context.Context) {
	if s.cfg.Site == "" {
		return
	}
	s.pub.mu.Lock()
	s.pub.active = true
	s.pub.mu.Unlock()
	defer func() {
		s.pub.mu.Lock()
		s.pub.active = false
		s.pub.mu.Unlock()
	}()

	s.replan(ctx)
	for {
		select {
		case <-ctx.Done():
			return
		case j := <-s.pub.jobs:
			s.run(ctx, j)
		}
	}
}

// start asks for a job, unless one is under way.
func (s *Server) start(kind string, dryRun bool) (*Job, error) {
	if s.cfg.Site == "" {
		return nil, jmap.Errorf("notConfigured", "the server wasn't told where the site is built")
	}
	p := &s.pub
	p.mu.Lock()
	defer p.mu.Unlock()
	if !p.active {
		return nil, jmap.Errorf("serverUnavailable", "the server isn't building or syncing now")
	}
	if p.running != nil {
		return nil, jmap.Errorf("siteBusy", "a %s is under way", p.running.Kind)
	}
	j := &Job{Kind: kind, DryRun: dryRun, Started: s.cfg.Now(), Log: []string{}}
	p.jobs <- j
	p.running = j
	p.changed()
	return j, nil
}

func (s *Server) run(ctx context.Context, j *Job) {
	var err error
	switch j.Kind {
	case "build":
		opts := site.Options{
			DB: s.cfg.DBPath, Library: s.cfg.Library, Out: s.cfg.Site,
			Log: func(line string) { s.logf(j, "%s", line) },
		}
		if !s.cfg.NoSearch {
			opts.Search = &site.Search{}
		}
		err = site.Build(ctx, opts)
	case "sync":
		err = s.sync(ctx, j)
	}
	if err != nil {
		s.logf(j, "failed: %v", err)
	}

	p := &s.pub
	p.mu.Lock()
	now := s.cfg.Now()
	j.Finished = &now
	if err != nil {
		msg := err.Error()
		j.Error = &msg
	}
	p.running = nil
	p.last = j
	if j.Kind == "build" {
		p.lastBuild = j
	} else if !j.DryRun {
		p.lastSync = j
	}
	p.changed()
	p.mu.Unlock()

	if ctx.Err() == nil {
		s.replan(ctx)
	}
}

func (s *Server) syncRequest(dryRun bool, log func(string), out io.Writer) publish.Request {
	return publish.Request{
		DB: s.store.DB, Site: s.cfg.Site, Record: s.cfg.Record,
		DryRun:        dryRun,
		BunnyPassword: s.cfg.BunnyPassword, BunnyAPIKey: s.cfg.BunnyAPIKey,
		Log: log, Stdout: out, Stderr: out,
	}
}

func (s *Server) sync(ctx context.Context, j *Job) error {
	out := s.lines(j)
	defer out.Close()
	o, err := publish.Sync(ctx, s.syncRequest(j.DryRun, func(line string) { s.logf(j, "%s", line) }, out))
	if o != nil && o.Bunny != nil {
		b := o.Bunny
		if j.DryRun {
			s.logf(j, "would upload %d and delete %d, and purge %d left by an earlier sync", len(b.Uploaded), len(b.Deleted), len(b.Unpurged))
		} else {
			s.logf(j, "uploaded %d and deleted %d", len(b.Uploaded), len(b.Deleted))
		}
	}
	return err
}

// replan makes the plan again, by a dry run of a sync.  rsync's dry run
// says what it would do only in its output, which the plan doesn't count,
// so only Bunny's plan has numbers.
func (s *Server) replan(ctx context.Context) {
	plan := &Plan{Made: s.cfg.Now()}
	o, err := publish.Sync(ctx, s.syncRequest(true, nil, io.Discard))
	if o != nil {
		plan.Target = o.Target
		if b := o.Bunny; b != nil {
			plan.Upload, plan.Delete, plan.Unpurged = len(b.Uploaded), len(b.Deleted), len(b.Unpurged)
		}
	}
	if err != nil {
		msg := err.Error()
		plan.Error = &msg
	}
	s.pub.mu.Lock()
	s.pub.plan = plan
	s.pub.changed()
	s.pub.mu.Unlock()
}

// siteBuild is Site/build: it starts a build, and answers at once.
func (s *Server) siteBuild(c *jmap.Call, raw json.RawMessage) (any, error) {
	var args struct {
		AccountID string `json:"accountId"`
	}
	if err := jmap.DecodeArgs(raw, &args); err != nil {
		return nil, err
	}
	if _, err := s.start("build", false); err != nil {
		return nil, err
	}
	return map[string]any{"accountId": args.AccountID}, nil
}

// siteSync is Site/sync: it starts a sync, or a dry run of one, and
// answers at once.
func (s *Server) siteSync(c *jmap.Call, raw json.RawMessage) (any, error) {
	var args struct {
		AccountID string `json:"accountId"`
		DryRun    bool   `json:"dryRun"`
	}
	if err := jmap.DecodeArgs(raw, &args); err != nil {
		return nil, err
	}
	if _, err := s.start("sync", args.DryRun); err != nil {
		return nil, err
	}
	return map[string]any{"accountId": args.AccountID}, nil
}

// siteGet is Site/get: the one Site, whose id is "site".
func (s *Server) siteGet(c *jmap.Call, raw json.RawMessage) (any, error) {
	var args struct {
		AccountID string    `json:"accountId"`
		IDs       *[]string `json:"ids"`
	}
	if err := jmap.DecodeArgs(raw, &args); err != nil {
		return nil, err
	}
	site, state := s.pub.snapshot()
	list, notFound := []any{}, []string{}
	if args.IDs == nil {
		list = append(list, site)
	} else {
		for _, id := range *args.IDs {
			if id == "site" {
				list = append(list, site)
			} else {
				notFound = append(notFound, id)
			}
		}
	}
	return map[string]any{"accountId": args.AccountID, "state": state, "list": list, "notFound": notFound}, nil
}
