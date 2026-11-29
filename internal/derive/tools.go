package derive

import (
	"context"
	"fmt"
	"os/exec"
	"regexp"
	"strconv"
	"strings"
)

// A tool is a program that renditions or facts are made with, and how to
// ask it its version.
type tool struct {
	name string
	args []string
}

var tools = []tool{
	{"vips", []string{"--version"}},
	{"vipsheader", []string{"--version"}},
	{"ffmpeg", []string{"-version"}},
	{"ffprobe", []string{"-version"}},
	{"exiftool", []string{"-ver"}},
}

// Tools runs each program that imports need, and returns the first line of
// what each says its version is, short of any copyright notice, by name.
// The error says what's missing, or too old to use: vips must be 8.15 or
// newer, since renditions are written with keep=none, which older versions
// refuse.
func Tools(ctx context.Context) (map[string]string, error) {
	versions := map[string]string{}
	var problems []string
	for _, t := range tools {
		out, err := exec.CommandContext(ctx, t.name, t.args...).Output()
		if err != nil {
			problems = append(problems, fmt.Sprintf("%s: %v", t.name, err))
			continue
		}
		line, _, _ := strings.Cut(strings.TrimSpace(string(out)), "\n")
		line, _, _ = strings.Cut(line, " Copyright")
		versions[t.name] = line
	}
	if v, ok := versions["vips"]; ok && !vipsIsNewEnough(v) {
		problems = append(problems, fmt.Sprintf("vips is %q, and must be 8.15 or newer", v))
	}
	if len(problems) > 0 {
		return versions, fmt.Errorf("programs that imports need: %s", strings.Join(problems, "; "))
	}
	return versions, nil
}

var vipsVersion = regexp.MustCompile(`^vips-(\d+)\.(\d+)`)

// vipsIsNewEnough reports whether what `vips --version` said, like
// "vips-8.16.1", is version 8.15 or newer.
func vipsIsNewEnough(said string) bool {
	m := vipsVersion.FindStringSubmatch(said)
	if m == nil {
		return false
	}
	major, _ := strconv.Atoi(m[1])
	minor, _ := strconv.Atoi(m[2])
	return major > 8 || major == 8 && minor >= 15
}
