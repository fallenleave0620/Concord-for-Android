package main

import (
	"bytes"
	"io/fs"
	"os"
	"path/filepath"
)

// Compare content, not timestamps: upgrades and restores can preserve mtimes.
// Only replace changed assets, one atomic write at a time, before the core starts.
func stageDashboard(src, dst string) error {
	if _, err := regular(filepath.Join(src, "index.html")); err != nil {
		return err
	}
	return filepath.WalkDir(src, func(path string, entry fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		rel, err := filepath.Rel(src, path)
		if err != nil {
			return err
		}
		target := filepath.Join(dst, rel)
		if entry.IsDir() {
			return stateDir(target, true)
		}
		data, err := regular(path)
		if err != nil {
			return err
		}
		old, err := regular(target)
		if err == nil && bytes.Equal(data, old) {
			return nil
		}
		if err != nil && !os.IsNotExist(err) {
			return err
		}
		return atomicStateFile(target, data)
	})
}
