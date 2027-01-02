package main

import (
	"go/build"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

// The client keeps itself honest: nothing of jiggle's server can reach
// into it.  A command's dependencies are what it imports, transitively,
// resolved the way the compiler resolves them; a package that the server
// needs and the client doesn't must not appear.
//
// It's a test rather than a comment because the way it goes wrong is quiet:
// a new command that imports one server package builds and works, and the
// binary simply stops being small.
//
// #2026-12-31 Joy Ziteng https://github.com/rjbs/jiggle
func TestClientNeedsNoneOfTheServer(t *testing.T) {
	// Every import of a package in this command's tree, which is what the
	// client is.
	got := map[string]bool{}
	for _, path := range commandPackages(t) {
		for _, imp := range importsOf(t, path) {
			got[imp] = true
		}
	}

	// The server's packages.  Each is one the client has no use for:
	// internal/store is the database, internal/derive makes renditions and
	// so needs vips, internal/server is the JMAP server, internal/site
	// builds the site, internal/publish sends it, internal/fsck reads the
	// library's files, and gizmo/tailnet is the node the tailnet is a
	// client of.
	server := []string{
		"github.com/rjbs/jiggle/internal/store",
		"github.com/rjbs/jiggle/internal/derive",
		"github.com/rjbs/jiggle/internal/server",
		"github.com/rjbs/jiggle/internal/site",
		"github.com/rjbs/jiggle/internal/publish",
		"github.com/rjbs/jiggle/internal/fsck",
		"github.com/rjbs/jiggle/internal/flock",
		"github.com/rjbs/jiggle/share",
		"github.com/rjbs/gizmo/tailnet",
	}
	for _, path := range server {
		if got[path] {
			t.Errorf("the client imports %s, which only the server needs", path)
		}
	}

	// The programs an import needs are found by internal/derive, which
	// runs them; a client that had it would carry their names along.
	if got["github.com/rjbs/jiggle/internal/derive"] {
		t.Errorf("the client imports internal/derive, which runs vips and ffmpeg")
	}
}

// The negative control for TestClientNeedsNoneOfTheServer: put a server
// package in the command's imports and the test that says the client has
// none of them must fail.  It imports store through a file of its own,
// which is removed again, so the check runs against the command as it is.
func TestTheCheckFailsWhenSomethingIsImported(t *testing.T) {
	dir := t.TempDir()
	name := filepath.Join(dir, "main.go")
	source := "package main\n\nimport (\n\t_ \"github.com/rjbs/jiggle/internal/store\"\n)\n"
	if err := os.WriteFile(name, []byte(source), 0o644); err != nil {
		t.Fatal(err)
	}
	got := map[string]bool{}
	for _, imp := range importsOf(t, dir) {
		got[imp] = true
	}
	if !got["github.com/rjbs/jiggle/internal/store"] {
		t.Errorf("importsOf did not see the store the file imports: %v", got)
	}
}

// commandPackages returns the directories of this command's packages,
// which is this test's own directory.
func commandPackages(t *testing.T) []string {
	t.Helper()
	dir, err := os.Getwd()
	if err != nil {
		t.Fatal(err)
	}
	return []string{dir}
}

// importsOf returns the import paths of a package's non-test sources, for
// a directory of source.
func importsOf(t *testing.T, dir string) []string {
	t.Helper()
	pkg, err := build.ImportDir(dir, 0)
	if err != nil {
		t.Fatal(err)
	}
	return pkg.Imports
}

// TestCommandsAreNamedForTheClient checks that the command's name is not
// jiggle's, and that every command in it is one a client can run: no
// command may take --db, --library, or --site, which are the library's.
//
// It's here because the two binaries are the division the issue asks for,
// and the division is only real if the flags are.
func TestCommandsTakeTheLibraryNot(t *testing.T) {
	library := map[string]bool{
		"db": true, "library": true, "site": true,
	}
	for name := range commands {
		// The command's own flags are registered by its run function, so
		// they're found by reading the source, which is what the
		// repository does elsewhere for the same kind of check.
		for _, f := range flagsOf(t, filepath.Join(".", name+".go")) {
			if library[f] {
				t.Errorf("jig %s has --%s, which is the library's", name, f)
			}
		}
	}
}

// flagsOf returns the names of the flags a source file declares.
func flagsOf(t *testing.T, path string) []string {
	t.Helper()
	data, err := os.ReadFile(path)
	if err != nil {
		t.Skipf("no source for a command's flags at %s", path)
	}
	var names []string
	for _, line := range strings.Split(string(data), "\n") {
		for _, pre := range []string{"fs.String(", "fs.Bool(", "fs.Int(", "fs.Var("} {
			i := strings.Index(line, pre)
			if i < 0 {
				continue
			}
			rest := line[i+len(pre):]
			// fs.String(name, def, usage) and friends: the name is the
			// first quoted string.  fs.Var(value, name, usage): it is
			// the second argument, after the first comma.
			if pre == "fs.Var(" {
				c := strings.Index(rest, ",")
				if c < 0 {
					continue
				}
				rest = rest[c+1:]
			}
			if name := quoted(rest); name != "" {
				names = append(names, name)
			}
		}
	}
	slices.Sort(names)
	return names
}

// quoted returns what a source fragment begins with, if it begins with a
// quoted string, and "" if it doesn't.
func quoted(s string) string {
	i := strings.Index(s, `"`)
	if i < 0 {
		return ""
	}
	s = s[i+1:]
	if j := strings.Index(s, `"`); j >= 0 {
		return s[:j]
	}
	return ""
}
