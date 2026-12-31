package main

import (
	"io"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func backupOutput(t *testing.T, args ...string) string {
	t.Helper()
	var out strings.Builder
	if err := runBackup(args, &out); err != nil {
		t.Fatal(err)
	}
	return strings.TrimSuffix(out.String(), "\n")
}

func TestBackupRoundTrip(t *testing.T) {
	root := t.TempDir()
	stateOK(t, "state-init", root)
	if backupOutput(t, "backups", root) != "" {
		t.Fatal("nonempty initial list")
	}
	statePut(t, root, profileFile, "# private\r\ndns: {}")
	statePut(t, root, dbFile, stateGet(t, root, dbFile)+"\n")
	id := backupOutput(t, "backup", root)
	if !backupID.MatchString(id) {
		t.Fatal("invalid backup id")
	}
	src := filepath.Join(root, "backups", id)
	for _, name := range backupNames {
		if stateGet(t, root, name) != stateGet(t, src, name) {
			t.Fatal(name)
		}
	}
	statePut(t, root, settingsFile, "# new\n"+stateGet(t, root, settingsFile))
	statePut(t, root, profileFile, "dns: {enable: false}")
	statePut(t, root, dbFile, strings.TrimSpace(stateGet(t, root, dbFile)))
	statePut(t, root, slotFile, "b\n")
	statePut(t, root, "runtime/other", "unchanged")
	prev := backupOutput(t, "restore", root, id)
	if !backupID.MatchString(prev) || prev == id || backupOutput(t, "backups", root) != prev+"\n"+id {
		t.Fatal("missing or misordered safety snapshot")
	}
	for _, name := range backupNames {
		if stateGet(t, root, name) != stateGet(t, src, name) || stateGet(t, root, name) == stateGet(t, filepath.Join(root, "backups", prev), name) {
			t.Fatal(name)
		}
	}
	if stateGet(t, root, "runtime/other") != "unchanged" {
		t.Fatal("unexpected file restored")
	}
	backupOutput(t, "restore", root, prev)
	if stateGet(t, root, slotFile) != "builtin\n" {
		t.Fatal("restored missing slot")
	}
}

func TestBackupSlotRotation(t *testing.T) {
	root := t.TempDir()
	stateOK(t, "state-init", root)
	dir := filepath.Join(root, "runtime", "cn.a")
	if err := os.Mkdir(dir, 0700); err != nil {
		t.Fatal(err)
	}
	statePut(t, dir, "ipv4-cn-ip", "1.0.1.0/24\n")
	statePut(t, dir, "ipv6-cn-ip", "2400::/32\n")
	statePut(t, root, slotFile, "a\n")
	id := backupOutput(t, "backup", root)
	statePut(t, root, slotFile, "builtin\n")
	backupOutput(t, "restore", root, id)
	if stateGet(t, root, slotFile) != "a\n" {
		t.Fatal("dropped matching list pair")
	}
	statePut(t, dir, "ipv6-cn-ip", "2401::/32\n")
	backupOutput(t, "restore", root, id)
	if stateGet(t, root, slotFile) != "builtin\n" {
		t.Fatal("restored rotated slot")
	}
}

func TestBackupRejectsUnsafePathsAndChanges(t *testing.T) {
	root := t.TempDir()
	stateOK(t, "state-init", root)
	id := backupOutput(t, "backup", root)
	dir := filepath.Join(root, "backups")
	for _, bad := range []string{"", ".", "..", "../" + id, id + "/", id + "\n", "v0.9", "/", "-"} {
		if runBackup([]string{"restore", root, bad}, io.Discard) == nil {
			t.Fatal("accepted unsafe ID")
		}
	}
	link := id + "1"
	if err := os.Symlink(id, filepath.Join(dir, link)); err != nil {
		t.Fatal(err)
	}
	if runBackup([]string{"restore", root, link}, io.Discard) == nil || backupOutput(t, "backups", root) != id {
		t.Fatal("followed directory link")
	}
	src := filepath.Join(dir, id)
	statePut(t, src, profileFile, "dns: {}")
	if runBackup([]string{"restore", root, id}, io.Discard) == nil || backupOutput(t, "backups", root) != id {
		t.Fatal("restored edited snapshot")
	}
	if err := os.Remove(filepath.Join(src, profileFile)); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(filepath.Join(root, profileFile), filepath.Join(src, profileFile)); err != nil {
		t.Fatal(err)
	}
	if runBackup([]string{"restore", root, id}, io.Discard) == nil {
		t.Fatal("followed file link")
	}
	other := t.TempDir()
	stateOK(t, "state-init", other)
	if err := os.Symlink(dir, filepath.Join(other, "backups")); err != nil {
		t.Fatal(err)
	}
	for _, op := range []string{"backup", "backups"} {
		if runBackup([]string{op, other}, io.Discard) == nil {
			t.Fatal("followed backups link")
		}
	}
}

func TestBackupRollback(t *testing.T) {
	root := t.TempDir()
	stateOK(t, "state-init", root)
	src := filepath.Join(root, "backups", backupOutput(t, "backup", root))
	d, err := readState(src)
	if err != nil {
		t.Fatal(err)
	}
	statePut(t, root, profileFile, "# retain\ndns: {}")
	statePut(t, root, slotFile, "b\n")
	prev := filepath.Join(root, "backups", backupOutput(t, "backup", root))
	// Simulate an edit after validation, detected at the last replacement.
	statePut(t, src, settingsFile, "bad")
	if applyBackup(root, src, prev, d) == nil {
		t.Fatal("accepted changed source")
	}
	for _, name := range backupNames {
		if stateGet(t, root, name) != stateGet(t, prev, name) {
			t.Fatal("rollback failed", name)
		}
	}
}
