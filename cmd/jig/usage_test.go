package main

import (
	"strings"
	"testing"
)

// The two binaries are the division the issue asks for, and the division
// is only real if the two usage lines say so: jig lists what it can do,
// and not what only jiggle can.
func TestUsageNamesJigsOwnCommands(t *testing.T) {
	names := make([]string, 0, len(commands))
	for name := range commands {
		names = append(names, name)
	}
	// The same sort that usage's does, so the line is the same every run.
	for i := 1; i < len(names); i++ {
		for j := i; j > 0 && names[j] < names[j-1]; j-- {
			names[j], names[j-1] = names[j-1], names[j]
		}
	}
	line := "usage: jig " + strings.Join(names, "|") + " [options]"

	if !strings.Contains(line, "jig ingest") {
		t.Errorf("jig's usage does not name ingest: %s", line)
	}
	for _, what := range []string{"serve", "build", "sync", "backup", "expire", "fsck"} {
		if strings.Contains(line, what) {
			t.Errorf("jig's usage names %s, which only jiggle has: %s", what, line)
		}
	}
}
