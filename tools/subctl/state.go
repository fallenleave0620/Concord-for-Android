package main

import (
	"bytes"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"unicode/utf8"

	"gopkg.in/yaml.v3"
)

type appSettings struct {
	Policy   string
	Packages []string
}

type rootState struct {
	Schema        int
	Mode, Secret  string
	Apps          appSettings
	CN            struct{ Flags, Slot string }
	Profile       string
	Subscriptions DB
}

var (
	badState     = errors.New("配置无效")
	stateSecret  = regexp.MustCompile(`^[0-9a-f]{48}$`)
	statePackage = regexp.MustCompile(`^[A-Za-z0-9_]+([.][A-Za-z0-9_]+)*$`)
)

// Validate the envelope, not the embedded Clash language. In particular,
// preserve comments, key order, DNS policy and line endings byte-for-byte.
func stateProfile(raw string) bool {
	var m object
	dec := yaml.NewDecoder(strings.NewReader(raw))
	return dec.Decode(&m) == nil && m != nil && dec.Decode(new(any)) == io.EOF
}

func (s rootState) validSettings() bool {
	if s.Schema != 1 || !stateSecret.MatchString(s.Secret) {
		return false
	}
	switch s.Mode {
	case "tun", "tproxy", "redir", "mixed":
	default:
		return false
	}
	switch s.CN.Flags {
	case "00", "01", "10", "11":
	default:
		return false
	}
	switch s.Apps.Policy {
	case "all", "deny":
	case "allow":
		if len(s.Apps.Packages) == 0 {
			return false
		}
	default:
		return false
	}
	if s.Apps.Packages == nil {
		return false
	}
	seen := make(map[string]bool)
	for _, pkg := range s.Apps.Packages {
		if seen[pkg] || !statePackage.MatchString(pkg) {
			return false
		}
		seen[pkg] = true
	}
	return true
}

func (s rootState) valid() bool {
	if !s.validSettings() {
		return false
	}
	switch s.CN.Slot {
	case "builtin", "a", "b":
	default:
		return false
	}
	db := s.Subscriptions
	if db.Items == nil || len(db.Items) > 20 || !stateProfile(s.Profile) {
		return false
	}
	if _, ok := db.Items[db.Active]; !ok && (db.Active != "" || len(db.Items) != 0) {
		return false
	}
	for id, p := range db.Items {
		u, err := url.Parse(p.URL)
		if id == "" || strings.TrimSpace(p.Name) == "" || len(p.Name) > 160 {
			return false
		}
		if err != nil || u.Scheme != "https" || u.Hostname() == "" || u.User != nil || strings.ContainsAny(p.URL, "\"\\\r\n\t ") {
			return false
		}
		if !validAgent(p.UserAgent) || len(p.Exclude) > 1024 || len(p.Raw) > limit || !stateProfile(p.Raw) {
			return false
		}
	}
	return true
}

// No merges or aliases in the state envelope. Mapping keys include arbitrary
// subscription IDs; KnownFields checks struct fields, not map entries.
func stateTree(n *yaml.Node, section string) bool {
	switch n.Kind {
	case yaml.MappingNode:
		seen := map[string]bool{}
		for i := 0; i < len(n.Content); i += 2 {
			k := n.Content[i]
			if (section == "bypass" || (section == "" && (k.Value == "ipv6" || k.Value == "shared-dns" || k.Value == "autostart"))) && n.Content[i+1].ShortTag() != "!!bool" {
				return false
			}
			if section == "cn" && k.Value == "flags" && n.Content[i+1].ShortTag() != "!!str" {
				return false
			}
			if k.Kind != yaml.ScalarNode || k.ShortTag() != "!!str" || seen[k.Value] {
				return false
			}
			seen[k.Value] = true
			if !stateTree(n.Content[i+1], k.Value) {
				return false
			}
		}
		return true
	case yaml.ScalarNode:
		switch n.ShortTag() {
		case "!!str", "!!int", "!!bool":
			return true
		}
		return false
	case yaml.SequenceNode, yaml.DocumentNode:
	default:
		return false
	}
	for _, c := range n.Content {
		if !stateTree(c, section) {
			return false
		}
	}
	return true
}

func legacyState(b []byte) (rootState, error) {
	var s rootState
	var doc yaml.Node
	dec := yaml.NewDecoder(bytes.NewReader(b))
	dec.KnownFields(true)
	if yaml.Unmarshal(b, &doc) != nil || !stateTree(&doc, "") || dec.Decode(&s) != nil || dec.Decode(new(any)) != io.EOF || !s.valid() {
		return rootState{}, badState
	}
	return s, nil
}

// Only migration may fill missing files. A partial runtime snapshot must
// never reset settings (especially the secret) during state-save.
func projectedState(dir string, migrate bool) (rootState, error) {
	s := rootState{Schema: 1, Mode: "tun", Profile: defaultsYAML, Subscriptions: DB{Items: map[string]Profile{}}}
	s.Apps.Policy = "all"
	s.Apps.Packages = []string{}
	s.CN.Flags, s.CN.Slot = "00", "builtin"
	for _, name := range []string{"mode", "secret", "apps", "cn.state", "subs.json", "profile.yaml"} {
		path := filepath.Join(dir, name)
		info, err := os.Lstat(path)
		if migrate && os.IsNotExist(err) {
			if name == "secret" {
				var key [24]byte
				if _, err := rand.Read(key[:]); err != nil {
					return s, err
				}
				s.Secret = hex.EncodeToString(key[:])
			}
			continue
		}
		if err != nil || !info.Mode().IsRegular() {
			return s, badState
		}
		b, err := os.ReadFile(path)
		if err != nil || !utf8.Valid(b) {
			return s, badState
		}
		text := strings.TrimSuffix(string(b), "\n")
		switch name {
		case "mode":
			s.Mode = text
		case "secret":
			s.Secret = text
		case "apps":
			lines := strings.Split(text, "\n")
			s.Apps.Policy = lines[0]
			s.Apps.Packages = lines[1:]
		case "cn.state":
			s.CN.Flags, s.CN.Slot, _ = strings.Cut(text, " ")
		case "profile.yaml":
			s.Profile = string(b)
		case "subs.json":
			var db DB
			if decodeDB(b, &db) != nil {
				return s, badState
			}
			s.Subscriptions = db
		}
	}
	if !s.valid() {
		return s, badState
	}
	return s, nil
}

func atomicStateFile(path string, data []byte) error {
	f, err := os.CreateTemp(filepath.Dir(path), ".state-*")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	if _, err = f.Write(data); err == nil {
		err = f.Sync()
	}
	if closeErr := f.Close(); err == nil {
		err = closeErr
	}
	if err != nil {
		return err
	}
	return os.Rename(f.Name(), path)
}

func (s rootState) export(dir string) error {
	b, err := json.Marshal(s.Subscriptions)
	if err != nil {
		return err
	}
	apps := append([]string{s.Apps.Policy}, s.Apps.Packages...)
	files := map[string]string{
		"mode": s.Mode + "\n", "secret": s.Secret + "\n",
		"apps": strings.Join(apps, "\n") + "\n", "cn.state": s.CN.Flags + " " + s.CN.Slot + "\n",
		"subs.json": string(b), "profile.yaml": s.Profile,
	}
	for name, text := range files {
		if err := atomicStateFile(filepath.Join(dir, name), []byte(text)); err != nil {
			return err
		}
	}
	return nil
}

func runState(args []string) error {
	op := args[0]
	count := 2
	if op == "state-export" || op == "state-save" {
		count = 3
	}
	if len(args) != count || !filepath.IsAbs(args[1]) || count == 3 && !filepath.IsAbs(args[2]) {
		return badState
	}
	root := args[1]
	if op == "state-install" || op == "state-boot" {
		return prepareInstall(root, op == "state-boot")
	}
	if op == "state-init" {
		return initState(root)
	}
	current, err := readState(root)
	if err != nil {
		return err
	}
	if op == "state-key" {
		_, err = fmt.Println(current.Secret)
		return err
	}
	run := args[2]
	if op == "state-export" {
		if err := os.MkdirAll(run, 0700); err != nil {
			return err
		}
	}
	a, err := os.Stat(root)
	if err != nil {
		return err
	}
	b, err := os.Lstat(run)
	if err != nil || !b.IsDir() || os.SameFile(a, b) {
		return badState
	}
	// The projection includes a subs.json and must never target its source.
	subs, err := os.Stat(filepath.Join(root, "subscriptions"))
	if err != nil || os.SameFile(subs, b) {
		return badState
	}
	if op == "state-export" {
		return current.snapshot(run)
	}
	return current.save(root, run)
}

func stateCommand(args []string) bool {
	if len(args) == 0 {
		return false
	}
	switch args[0] {
	case "tune-get", "tune-set":
		t, err := runTuning(args)
		need(err == nil, "调优参数或配置无效，请检查设置后重试")
		if args[0] == "tune-get" {
			output(t)
		}
		return true
	case "backup", "backups", "restore":
		need(runBackup(args, os.Stdout) == nil, "备份或恢复失败，请检查配置和备份目录")
		return true
	case "state-install", "state-boot", "state-init", "state-export", "state-save", "state-key":
		// Parser diagnostics may contain subscription URLs or secrets.
		need(runState(args) == nil, "配置无效或读写失败")
		return true
	}
	return false
}
