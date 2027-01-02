// Command jig is jiggle's client: the part of jiggle that a person runs
// wherever the photos are, talking to a server over JMAP.
//
// It has no database, no library, and none of the programs an import needs
// — no vips, ffmpeg, or exiftool — so it's small enough to put on a phone,
// a laptop, or someone else's machine, and to build with:
//
//	go install github.com/rjbs/jiggle/cmd/jig@latest
//
//	jig ingest [--url URL] [--no-wait] [--discard-failed] FILE-OR-DIR...
//
// The commands that need the library — serve, build, sync, backup, expire,
// fsck — stay in jiggle, on the library's host.
package main

import (
	"context"
	"flag"
	"fmt"
	"maps"
	"os"
	"slices"
	"strings"
)

// commands are jig's commands, by name.  Each is in the package's own file
// so that adding one is adding a file and a line.
var commands = map[string]func(context.Context, []string) error{
	"ingest": runIngest,
}

func main() {
	if len(os.Args) < 2 {
		usage()
	}
	ctx := context.Background()
	run, ok := commands[os.Args[1]]
	if !ok {
		usage()
	}
	if err := run(ctx, os.Args[2:]); err != nil {
		fmt.Fprintln(os.Stderr, "jig:", err)
		os.Exit(1)
	}
}

func usage() {
	names := slices.Sorted(maps.Keys(commands))
	fmt.Fprintf(os.Stderr, "usage: jig %s [options]; jig COMMAND -h for options\n",
		strings.Join(names, "|"))
	os.Exit(2)
}

// parse parses a command's flags, checks that the required ones were given,
// and complains about a leftover argument.  It is jiggle's parse, with the
// program's name spelled for this one.
func parse(fs *flag.FlagSet, args []string, required ...string) {
	fs.Parse(args)
	for _, name := range required {
		if fs.Lookup(name).Value.String() == "" {
			fmt.Fprintf(os.Stderr, "jig %s: --%s is required\n", fs.Name(), name)
			fs.Usage()
			os.Exit(2)
		}
	}
	if fs.NArg() > 0 {
		fmt.Fprintf(os.Stderr, "jig %s: unexpected argument %q\n", fs.Name(), fs.Arg(0))
		fs.Usage()
		os.Exit(2)
	}
}
