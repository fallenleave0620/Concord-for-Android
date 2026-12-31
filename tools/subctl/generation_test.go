package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestGenerationInterrupted(t *testing.T) {
	r := t.TempDir()
	for _, dir := range []string{"rules", "cache", "subscriptions", "runtime", "logs", "backups"} {
		if err := os.Mkdir(filepath.Join(r, dir), 0700); err != nil {
			t.Fatal(err)
		}
		statePut(t, r, dir+"/old", "old")
	}
	statePut(t, r, "config.yaml", "invalid: [")
	stateOK(t, "state-install", r)
	name := stateGet(t, r, requestFile)
	stateOK(t, "state-install", r)
	if stateGet(t, r, requestFile) != name {
		t.Fatal("lost pending reset")
	}
	prev := filepath.Join(r, "backups", name, "previous")
	if err := os.Mkdir(prev, 0700); err != nil {
		t.Fatal(err)
	}
	statePut(t, prev, "config.yaml", "occupied")
	if prepareInstall(r, true) == nil || stateGet(t, r, "config.yaml") != "invalid: [" {
		t.Fatal("collision ignored")
	}
	if err := os.Remove(filepath.Join(prev, "config.yaml")); err != nil {
		t.Fatal(err)
	}
	stateOK(t, "state-boot", r)
	for _, dir := range []string{"rules", "cache", "subscriptions", "runtime"} {
		if stateGet(t, prev, dir+"/old") != "old" {
			t.Fatal(dir)
		}
		if _, err := os.Stat(filepath.Join(r, dir, "old")); !os.IsNotExist(err) {
			t.Fatal(dir)
		}
	}
	if stateGet(t, r, "logs/old") != "old" || stateGet(t, r, "backups/old") != "old" {
		t.Fatal("unrelated data lost")
	}
	statePut(t, r, requestFile, name)
	secret := stateGet(t, r, "settings.yaml")
	stateOK(t, "state-boot", r)
	if stateGet(t, r, "settings.yaml") != secret {
		t.Fatal("reset repeated")
	}
	statePut(t, r, epochFile, "999")
	if prepareInstall(r, false) == nil {
		t.Fatal("downgrade accepted")
	}
}
