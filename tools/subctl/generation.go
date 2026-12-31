package main

import (
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
)

// Increment only for incompatible configuration changes, never for a release bump.
const generation = 1
const epochFile = ".config-generation"
const requestFile = ".reset-request"

func prepareInstall(root string, boot bool) error {
	if stateDir(root, false) != nil {
		return badState
	}
	stamp := filepath.Join(root, epochFile)
	request := filepath.Join(root, requestFile)
	target := strconv.Itoa(generation)
	pending, err := regular(request)
	if err == nil {
		if !regexp.MustCompile(`^reset-` + target + `-[0-9]+$`).Match(pending) {
			return badState
		}
		if !boot {
			return nil
		}
		return finishReset(root, string(pending), target)
	}
	if !os.IsNotExist(err) {
		return err
	}
	data, err := regular(stamp)
	if err == nil {
		n, e := strconv.Atoi(strings.TrimSpace(string(data)))
		if e != nil || n < 1 || n > generation {
			return badState
		}
		if n == generation {
			if boot {
				return nil
			}
			_, e = readState(root)
			return e
		}
	} else if !os.IsNotExist(err) {
		return err
	}
	// No implicit reset at boot, even if a marker was accidentally removed.
	if boot {
		return badState
	}
	entries, err := os.ReadDir(root)
	if err != nil {
		return err
	}
	legacy := false
	for _, item := range entries {
		switch item.Name() {
		case "logs", "backups":
		default:
			legacy = true
		}
	}
	if !legacy {
		if err := initState(root); err != nil {
			return err
		}
		if err := runState([]string{"state-export", root, filepath.Join(root, "runtime")}); err != nil {
			return err
		}
		return atomicStateFile(stamp, []byte(target+"\n"))
	}
	backups := filepath.Join(root, "backups")
	if err := stateDir(backups, true); err != nil {
		return err
	}
	dir, err := os.MkdirTemp(backups, fmt.Sprintf("reset-%d-", generation))
	if err != nil {
		return err
	}
	return atomicStateFile(request, []byte(filepath.Base(dir)))
}

// A private same-filesystem archive doubles as a journal. Never parse the old
// configuration or merge it into the new profile. Publish the generation last.
func finishReset(root, name, target string) error {
	base := filepath.Join(root, "backups")
	dir := filepath.Join(base, name)
	if stateDir(base, false) != nil || stateDir(dir, false) != nil {
		return badState
	}
	old := filepath.Join(dir, "previous")
	fresh := filepath.Join(dir, "factory")
	sealed := filepath.Join(dir, "isolated")
	if _, err := regular(sealed); os.IsNotExist(err) {
		if stateDir(old, true) != nil {
			return badState
		}
		// Prepare a validated factory snapshot before moving anything out of use.
		if stateDir(fresh, true) != nil {
			return badState
		}
		if err := initState(fresh); err != nil {
			return err
		}
		if err := runState([]string{"state-export", fresh, filepath.Join(fresh, "runtime")}); err != nil {
			return err
		}
		entries, err := os.ReadDir(root)
		if err != nil {
			return err
		}
		for _, item := range entries {
			key := item.Name()
			switch key {
			case "logs", "backups", requestFile:
				continue
			}
			dst := filepath.Join(old, key)
			if _, err := os.Lstat(dst); !os.IsNotExist(err) {
				return badState
			}
			if err := os.Rename(filepath.Join(root, key), dst); err != nil {
				return err
			}
		}
		if err := atomicStateFile(sealed, []byte(target)); err != nil {
			return err
		}
	} else if err != nil {
		return err
	}
	if stateDir(fresh, false) != nil {
		return badState
	}
	for _, key := range []string{profileFile, "subscriptions", "runtime", settingsFile} {
		src, dst := filepath.Join(fresh, key), filepath.Join(root, key)
		if _, err := os.Lstat(src); os.IsNotExist(err) {
			continue
		} else if err != nil {
			return err
		}
		if _, err := os.Lstat(dst); !os.IsNotExist(err) {
			return badState
		}
		if err := os.Rename(src, dst); err != nil {
			return err
		}
	}
	if _, err := readState(root); err != nil {
		return err
	}
	if err := atomicStateFile(filepath.Join(root, epochFile), []byte(target+"\n")); err != nil {
		return err
	}
	return os.Remove(filepath.Join(root, requestFile))
}
