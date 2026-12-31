package main

import (
	"bytes"
	"crypto/rand"
	"crypto/sha256"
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

type rootState struct {
	Schema       int
	Mode, Secret string
	Apps         struct {
		Policy   string
		Packages []string
	}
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

func (s rootState) valid() bool {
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
	switch s.CN.Slot {
	case "builtin", "a", "b":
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
		if len(p.Raw) > limit || !stateProfile(p.Raw) {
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

func readState(path string) (rootState, error) {
	var s rootState
	b, err := os.ReadFile(path)
	if err != nil {
		return s, err
	}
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
	s := rootState{Schema: 1, Mode: "tun", Profile: "{}\n", Subscriptions: DB{Items: map[string]Profile{}}}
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
			dec := json.NewDecoder(bytes.NewReader(b))
			dec.DisallowUnknownFields()
			if dec.Decode(&db) != nil || dec.Decode(new(any)) != io.EOF {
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
	// Upgrade only byte-identical shipped profiles, never edited YAML.
	switch fmt.Sprintf("%x", sha256.Sum256([]byte(s.Profile))) {
	case "d1b7ac7d51ad3394b7e7986bcd7de42deeb1af42500b496225154e58e9e6ec55",
		"5170fef70b478b8996d440525fb97b8e09c13af060e0662a3dab2a98ec8dbb00":
		s.Profile = defaultsYAML
	}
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
	path := filepath.Join(root, "config.yaml")
	info, err := os.Lstat(path)
	if op == "state-init" && os.IsNotExist(err) {
		return importState(path, root, true)
	}
	if err != nil || !info.Mode().IsRegular() {
		return badState
	}
	s, err := readState(path)
	if err != nil {
		return err
	}
	switch op {
	case "state-init":
		return nil
	case "state-key":
		_, err = fmt.Println(s.Secret)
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
	if op == "state-export" {
		return s.export(run)
	}
	return importState(path, run, false)
}

func importState(path, dir string, migrate bool) error {
	s, err := projectedState(dir, migrate)
	if err != nil {
		return err
	}
	data, err := yaml.Marshal(s)
	if err != nil {
		return err
	}
	const guide = `# Concord Root · 修改前备份，保存后重启服务。含密钥和订阅，请勿分享。
# 接管模式 mode：tun / tproxy / redir / mixed（不是 profile 内的 mode）
# 名单 apps.policy：all 全部 / deny 黑名单 / allow 白名单；packages 填包名，白名单不能为空。
# 国内绕过 cn.flags： TProxy 提前绕过，按 IPv4、IPv6 顺序填写，例如 "10" 仅绕过 IPv4。
# 本地配置 profile： 无订阅时使用的 Clash 配置，保留缩进。订阅请在 WebUI 管理。
`
	return atomicStateFile(path, append([]byte(guide), data...))
}

func stateCommand(args []string) bool {
	if len(args) == 0 {
		return false
	}
	switch args[0] {
	case "state-init", "state-export", "state-save", "state-key":
		// Parser diagnostics may contain subscription URLs or secrets.
		need(runState(args) == nil, "配置无效或读写失败")
		return true
	}
	return false
}
