package main

import (
	"bytes"
	"crypto/sha256"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"
)

var backupID = regexp.MustCompile(`^[0-9]{8}T[0-9]{6}-[0-9]{9}Z-[0-9]+$`)

// Keep settings (including the controller secret) and subscription data private.
// Only publish a complete snapshot; never include cache, logs or executables.
var backupNames = []string{profileFile, dbFile, slotFile, settingsFile}

// Updated lists rotate between a and b and are not part of a configuration
// backup. Only reuse the slot if both lists still match the original pair.
func slotFingerprint(root, slot string) string {
	if slot != "a" && slot != "b" {
		return ""
	}
	dir := filepath.Join(root, "runtime", "cn."+slot)
	if stateDir(dir, false) != nil {
		return ""
	}
	var sums string
	for _, file := range []string{"ipv4-cn-ip", "ipv6-cn-ip"} {
		path := filepath.Join(dir, file)
		info, err := os.Lstat(path)
		if err != nil || !info.Mode().IsRegular() || info.Size() <= 0 || info.Size() > 1<<20 {
			return ""
		}
		b, err := regular(path)
		if err != nil {
			return ""
		}
		sums += fmt.Sprintf("%x", sha256.Sum256(b))
	}
	return sums
}

func saveBackup(root string) (string, error) {
	d, err := readState(root)
	if err != nil {
		return "", err
	}
	dir := filepath.Join(root, "backups")
	if err := stateDir(dir, true); err != nil {
		return "", err
	}
	prefix := time.Now().UTC().Format("20060102T150405.000000000Z-")
	tmp, err := os.MkdirTemp(dir, "."+strings.Replace(prefix, ".", "-", 1))
	if err != nil {
		return "", err
	}
	defer os.RemoveAll(tmp)
	for _, sub := range []string{"subscriptions", "runtime"} {
		if err := os.Mkdir(filepath.Join(tmp, sub), 0700); err != nil {
			return "", err
		}
	}
	for _, name := range backupNames {
		b, err := regular(filepath.Join(root, name))
		if err != nil || sha256.Sum256(b) != d.digests[name] {
			return "", badState
		}
		if err := atomicStateFile(filepath.Join(tmp, name), b); err != nil {
			return "", err
		}
	}
	stamp := d.revision + "\n" + slotFingerprint(root, d.CN.Slot)
	if err := atomicStateFile(filepath.Join(tmp, stampFile), []byte(stamp)); err != nil {
		return "", err
	}
	id := strings.TrimPrefix(filepath.Base(tmp), ".")
	path := filepath.Join(dir, id)
	if _, err := os.Lstat(path); !os.IsNotExist(err) {
		return "", badState
	}
	if err := os.Rename(tmp, path); err != nil {
		return "", err
	}
	return id, nil
}

func listBackups(dir string, out io.Writer) error {
	if _, err := os.Lstat(dir); os.IsNotExist(err) {
		return nil
	}
	if err := stateDir(dir, false); err != nil {
		return err
	}
	entries, err := os.ReadDir(dir)
	if err != nil {
		return err
	}
	// ReadDir sorts by name; reverse the UTC timestamp order.
	for i := len(entries) - 1; i >= 0; i-- {
		e := entries[i]
		if !e.IsDir() || !backupID.MatchString(e.Name()) {
			continue
		}
		info, err := os.Lstat(filepath.Join(dir, e.Name(), stampFile))
		if err == nil && info.Mode().IsRegular() {
			if _, err := fmt.Fprintln(out, e.Name()); err != nil {
				return err
			}
		}
	}
	return nil
}

func restoreBackup(root, id string) (string, error) {
	dir := filepath.Join(root, "backups")
	if !backupID.MatchString(id) || stateDir(dir, false) != nil {
		return "", badState
	}
	src := filepath.Join(dir, id)
	if stateDir(src, false) != nil {
		return "", badState
	}
	d, err := readState(src)
	if err != nil {
		return "", err
	}
	stamp, err := regular(filepath.Join(src, stampFile))
	rev, lists, ok := strings.Cut(string(stamp), "\n")
	if err != nil || !ok || rev != d.revision {
		return "", badState
	}
	previous, err := saveBackup(root)
	if err != nil {
		return "", err
	}
	if d.CN.Slot != "builtin" && (lists == "" || lists != slotFingerprint(root, d.CN.Slot)) {
		d.CN.Slot = "builtin"
	}
	return previous, applyBackup(root, src, filepath.Join(dir, previous), d)
}

// ctl holds the lock and stops the service. Check for concurrent manual
// edits before each replacement. Undo only files already replaced by us.
func applyBackup(root, src, previous string, d diskState) (err error) {
	var changed []string
	defer func() {
		if err == nil {
			return
		}
		for i := len(changed) - 1; i >= 0; i-- {
			name := changed[i]
			b, e := regular(filepath.Join(previous, name))
			if e != nil || atomicStateFile(filepath.Join(root, name), b) != nil {
				err = fmt.Errorf("回滚失败，原配置备份 %s", filepath.Base(previous))
			}
		}
	}()
	for _, name := range backupNames {
		path := filepath.Join(root, name)
		b, err := regular(filepath.Join(src, name))
		if err != nil || sha256.Sum256(b) != d.digests[name] {
			return badState
		}
		if name == slotFile && strings.TrimSuffix(string(b), "\n") != d.CN.Slot {
			b = []byte("builtin\n")
		}
		old, err := regular(filepath.Join(previous, name))
		if err != nil {
			return err
		}
		current, err := regular(path)
		if err != nil || !bytes.Equal(current, old) {
			return badState
		}
		if bytes.Equal(current, b) {
			continue
		}
		if err := atomicStateFile(path, b); err != nil {
			return err
		}
		changed = append(changed, name)
	}
	return nil
}

func runBackup(args []string, out io.Writer) error {
	if len(args) < 2 || !filepath.IsAbs(args[1]) || filepath.Clean(args[1]) != args[1] || stateDir(args[1], false) != nil {
		return badState
	}
	root := args[1]
	var id string
	var err error
	switch {
	case args[0] == "backups" && len(args) == 2:
		return listBackups(filepath.Join(root, "backups"), out)
	case args[0] == "backup" && len(args) == 2:
		id, err = saveBackup(root)
	case args[0] == "restore" && len(args) == 3:
		id, err = restoreBackup(root, args[2])
	default:
		return badState
	}
	if err != nil {
		return err
	}
	_, err = fmt.Fprintln(out, id)
	return err
}
