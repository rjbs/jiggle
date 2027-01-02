BINDIR ?= $(HOME)/bin

.PHONY: install client test deploy
install:
	mkdir -p $(BINDIR)
	go build -o $(BINDIR)/jiggle ./cmd/jiggle

# The client, which is what a person runs wherever the photos are: it
# needs no database, no library, and none of the programs an import does,
# so it is small, and can be installed with go install as well.
client:
	mkdir -p $(BINDIR)
	go build -o $(BINDIR)/jig ./cmd/jig

# The tests skip what they haven't the programs for: vips, ffmpeg, exiftool
# and node.  Those that drive the editor in a browser run only with
# JIGGLE_PLAYWRIGHT set to a directory where Playwright is installed.
test:
	go vet ./...
	go test ./...

# Put the server into service on this host, as deploy/jiggle.service runs
# it.  The binary is root's, so the service can't replace it; installing it
# and restarting happen under one sudo, so there's one password prompt.
# -- claude, 2026-11-29
deploy: test
	go build -o jiggle.new ./cmd/jiggle
	sudo sh -c 'install -o root -g root -m 755 jiggle.new /usr/local/bin/jiggle && systemctl restart jiggle && systemctl --no-pager status jiggle | head -n 3'
	rm jiggle.new
