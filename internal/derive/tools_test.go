package derive

import "testing"

func vipsVersionIs(t *testing.T, said string, newEnough bool) {
	t.Helper()
	if got := vipsIsNewEnough(said); got != newEnough {
		t.Errorf("vipsIsNewEnough(%q): got %v, want %v", said, got, newEnough)
	}
}

func TestVipsIsNewEnough(t *testing.T) {
	vipsVersionIs(t, "vips-8.16.1", true)
	vipsVersionIs(t, "vips-8.15.0", true)
	vipsVersionIs(t, "vips-9.0.0", true)
	vipsVersionIs(t, "vips-8.14.1", false)
	vipsVersionIs(t, "vips-7.42.3", false)
	vipsVersionIs(t, "something else", false)
}
