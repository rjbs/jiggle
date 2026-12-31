package main

import (
	"context"
	"flag"
	"fmt"
	"os"
	"sort"

	"github.com/rjbs/jiggle/internal/derive"
	"github.com/rjbs/jiggle/internal/store"
)

// runStale says which of a library's renditions are not what the recipes
// would make of them now, and which a recipe asks for and no photo has.  It
// changes nothing: a mistake here would remake every rendition in the
// library, so it says what it would do first.  See GH#30.
//
// Asking for a remake is done by setting a photo's importJob to its own
// blob, which is what --remake does; without it, only the list is printed.
func runStale(ctx context.Context, args []string) error {
	fs := flag.NewFlagSet("stale", flag.ExitOnError)
	dbPath := fs.String("db", "", "the database, which a server may be running on")
	really := fs.Bool("really", false, "ask for each stale photo's renditions to be made again, by setting its importJob")
	parse(fs, args, "db")

	s, err := store.Open(*dbPath)
	if err != nil {
		return err
	}
	defer s.Close()

	want := map[string][]store.Wanted{}
	for _, mediaType := range []string{"photo", "video"} {
		for _, r := range derive.RecipesFor(mediaType) {
			want[mediaType] = append(want[mediaType],
				store.Wanted{Name: r.Name, Version: r.VersionFor(mediaType)})
		}
	}

	stale, err := s.StaleRenditions(ctx, want)
	if err != nil {
		return err
	}
	if len(stale) == 0 {
		fmt.Println("every rendition is what the recipes would make of it")
		return nil
	}

	// Group by photo, so that a person sees one photo and everything wrong
	// with it, rather than a list of renditions in no particular order.
	byPhoto := map[string][]store.StaleRendition{}
	var photos []string
	for _, f := range stale {
		if _, seen := byPhoto[f.PhotoID]; !seen {
			photos = append(photos, f.PhotoID)
		}
		byPhoto[f.PhotoID] = append(byPhoto[f.PhotoID], f)
	}
	sort.Strings(photos)

	remake := map[string]bool{}
	for _, id := range photos {
		fmt.Printf("%s:\n", id)
		for _, f := range byPhoto[id] {
			switch f.Reason {
			case store.MissingRendition:
				fmt.Printf("  %s: missing; a recipe asks for it and the photo does not have one\n", f.Name)
			case store.UnknownRendition:
				fmt.Printf("  %s: no recipe makes it any more\n", f.Name)
			default:
				fmt.Printf("  %s: %s (made from %s at version %s, turn %d; wanted %s at version %s, turn %d)\n",
					f.Name, f.Reason,
					f.RecordedOriginal, f.RecordedVersion, f.RecordedRotate,
					f.WantedOriginal, f.WantedVersion, f.WantedRotate)
			}
			remake[id] = true
		}
	}

	if !*really {
		fmt.Printf("\n%d rendition(s) of %d photo(s) would be made again; --really asks for them\n",
			len(stale), len(photos))
		return nil
	}

	asked, skipped := 0, 0
	for _, id := range photos {
		did, err := s.AskForRemake(ctx, id)
		if err != nil {
			fmt.Fprintf(os.Stderr, "not asked: %s: %v\n", id, err)
			skipped++
			continue
		}
		if !did {
			// Its import is already under way, or it has no original.
			skipped++
			continue
		}
		asked++
	}
	fmt.Printf("asked %d photo(s) to make their renditions again", asked)
	if skipped > 0 {
		fmt.Printf(", and left %d alone (an import is under way, or no original)", skipped)
	}
	fmt.Println()
	return nil
}
