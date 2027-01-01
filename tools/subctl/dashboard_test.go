package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestDashboardReuseAndRepair(t *testing.T) {
	src, dst := t.TempDir(), t.TempDir()
	file := filepath.Join(dst, "index.html")
	if err := os.WriteFile(filepath.Join(src, "index.html"), []byte("good"), 0600); err != nil {
		t.Fatal(err)
	}
	syncUI := func() {
		t.Helper()
		if err := stageDashboard(src, dst); err != nil {
			t.Fatal(err)
		}
	}
	syncUI()
	before, err := os.Stat(file)
	if err != nil {
		t.Fatal(err)
	}
	syncUI()
	if after, err := os.Stat(file); err != nil || !os.SameFile(before, after) {
		t.Fatal("unchanged dashboard rewritten")
	}
	if err := os.WriteFile(file, []byte("oops"), 0600); err != nil {
		t.Fatal(err)
	}
	syncUI()
	if b, err := os.ReadFile(file); err != nil || string(b) != "good" {
		t.Fatal("corrupt asset not repaired")
	}
}
