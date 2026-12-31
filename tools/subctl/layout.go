package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"unicode/utf8"

	"gopkg.in/yaml.v3"
)

const (
	settingsFile = "settings.yaml"
	profileFile  = "config.yaml"
	dbFile       = "subscriptions/subs.json"
	slotFile     = "runtime/cn.slot"
	backupFile   = "backups/v0.9/config.yaml"
	stampFile    = ".state-revision"
)

type settings struct {
	Autostart  *bool   `yaml:"autostart,omitempty"`
	SharedDNS  *bool   `yaml:"shared-dns,omitempty"`
	IPv6       *bool   `yaml:"ipv6,omitempty"`
	Tuning     *tuning `yaml:"tuning,omitempty"`
	Mode       string
	Apps       appSettings
	Bypass     struct{ IPv4, IPv6 *bool }
	Controller struct{ Secret string }
}

func (s rootState) settings() settings {
	cfg := settings{Mode: s.Mode, Apps: s.Apps}
	cfg.Controller.Secret = s.Secret
	v4, v6 := s.CN.Flags[0] == '1', s.CN.Flags[1] == '1'
	cfg.Bypass.IPv4, cfg.Bypass.IPv6 = &v4, &v6
	return cfg
}

type diskState struct {
	autostart bool
	sharedDNS bool
	ipv6      bool
	tuning    tuning
	digests   map[string][sha256.Size]byte
	rootState
	document yaml.Node
	revision string
}

// Refuse symlinks, directories and devices, including in internal subdirectories.
func regular(path string) ([]byte, error) {
	info, err := os.Lstat(path)
	if err != nil {
		return nil, err
	}
	if !info.Mode().IsRegular() {
		return nil, badState
	}
	return os.ReadFile(path)
}

func stateDir(path string, create bool) error {
	if create {
		if err := os.Mkdir(path, 0700); err != nil && !os.IsExist(err) {
			return err
		}
	}
	info, err := os.Lstat(path)
	if err != nil || !info.IsDir() {
		return badState
	}
	return nil
}

// Read just the settings for the home page, without loading profiles or subscriptions.
func networkSummary(root string) (diskState, error) {
	var d diskState
	b, err := regular(filepath.Join(root, settingsFile))
	if err != nil {
		return d, err
	}
	err = d.decodeSettings(b)
	return d, err
}

func (d *diskState) decodeSettings(b []byte) error {
	if !utf8.Valid(b) {
		return badState
	}
	d.tuning = defaultTuning()
	cfg := settings{Tuning: &d.tuning}
	dec := yaml.NewDecoder(bytes.NewReader(b))
	dec.KnownFields(true)
	if yaml.Unmarshal(b, &d.document) != nil || !stateTree(&d.document, "") || dec.Decode(&cfg) != nil || dec.Decode(new(any)) != io.EOF || cfg.Tuning == nil || !cfg.Tuning.valid() || cfg.Bypass.IPv4 == nil || cfg.Bypass.IPv6 == nil {
		return badState
	}
	d.autostart = cfg.Autostart == nil || *cfg.Autostart
	d.sharedDNS = cfg.SharedDNS == nil || *cfg.SharedDNS
	d.ipv6 = cfg.IPv6 != nil && *cfg.IPv6
	d.tuning = *cfg.Tuning
	d.Schema, d.Mode, d.Apps, d.Secret = 1, cfg.Mode, cfg.Apps, cfg.Controller.Secret
	for _, enabled := range []bool{*cfg.Bypass.IPv4, *cfg.Bypass.IPv6} {
		if enabled {
			d.CN.Flags += "1"
		} else {
			d.CN.Flags += "0"
		}
	}

	if !d.validSettings() {
		return badState
	}
	return nil
}

func readState(root string) (diskState, error) {
	return readLayout(root, settingsFile)
}

func readLayout(root, settingsName string) (diskState, error) {
	var d diskState
	for _, sub := range []string{"subscriptions", "runtime"} {
		if err := stateDir(filepath.Join(root, sub), false); err != nil {
			return d, err
		}
	}
	d.digests = make(map[string][sha256.Size]byte)
	h := sha256.New()
	for _, name := range []string{settingsName, profileFile, dbFile, slotFile} {
		b, err := regular(filepath.Join(root, name))
		if err != nil || !utf8.Valid(b) {
			return d, badState
		}
		sum := sha256.Sum256(b)
		d.digests[name] = sum
		h.Write(sum[:])
		switch name {
		case settingsName:
			if err := d.decodeSettings(b); err != nil {
				return d, err
			}
		case profileFile:
			d.Profile = string(b)
		case dbFile:
			if err := decodeDB(b, &d.Subscriptions); err != nil {
				return d, err
			}
		case slotFile:
			d.CN.Slot = strings.TrimSuffix(string(b), "\n")
		}
	}
	if !d.valid() {
		return d, badState
	}
	d.revision = fmt.Sprintf("%x", h.Sum(nil))
	return d, nil
}

func decodeDB(b []byte, db *DB) error {
	dec := json.NewDecoder(bytes.NewReader(b))
	dec.DisallowUnknownFields()
	if dec.Decode(db) != nil || dec.Decode(new(any)) != io.EOF {
		return badState
	}
	return nil
}

func (d diskState) snapshot(run string) error {
	stamp := filepath.Join(run, stampFile)
	if err := atomicStateFile(stamp, nil); err != nil {
		return err
	}
	if err := atomicStateFile(filepath.Join(run, "ipv6"), []byte(fmt.Sprintln(d.ipv6))); err != nil {
		return err
	}
	if err := atomicStateFile(filepath.Join(run, "shared-dns"), []byte(fmt.Sprintln(d.sharedDNS))); err != nil {
		return err
	}
	tune, err := json.Marshal(d.tuning)
	if err != nil {
		return err
	}
	if err := atomicStateFile(filepath.Join(run, tuningFile), tune); err != nil {
		return err
	}
	if err := d.export(run); err != nil {
		return err
	}
	return atomicStateFile(stamp, []byte(d.revision))
}

// Patch the existing tree rather than serializing the entire struct: preserve
// user comments, key order and scalar styles on WebUI changes.
func patchSettings(dst, src *yaml.Node) {
	if src.Kind == yaml.MappingNode {
		for i := 0; i < len(src.Content); i += 2 {
			found := false
			for j := 0; j < len(dst.Content); j += 2 {
				if dst.Content[j].Value == src.Content[i].Value {
					found = true
					patchSettings(dst.Content[j+1], src.Content[i+1])
					break
				}
			}
			if !found {
				dst.Content = append(dst.Content, src.Content[i], src.Content[i+1])
			}
		}
	} else if src.Kind == yaml.SequenceNode {
		var before, after []string
		dst.Decode(&before)
		src.Decode(&after)
		if !reflect.DeepEqual(before, after) {
			dst.Content = src.Content
		}
	} else if dst.Kind != src.Kind || dst.Value != src.Value || dst.ShortTag() != src.ShortTag() {
		dst.Kind, dst.Content, dst.Alias = src.Kind, nil, nil
		dst.Value, dst.Tag, dst.Style = src.Value, src.Tag, src.Style
	}
}

// ctl serializes changes and exports before every operation. Each operation
// changes one persistent file. Reject torn, stale, or mixed snapshots instead
// of partially committing them. Never copy generated profile data back.
func (d diskState) save(root, run string) error {
	stamp, err := regular(filepath.Join(run, stampFile))
	if err != nil || string(stamp) != d.revision {
		return badState
	}
	next, err := projectedState(run, false)
	if err != nil || next.Profile != d.Profile || next.Secret != d.Secret {
		return badState
	}
	var name string
	var data []byte
	if !reflect.DeepEqual(d.settings(), next.settings()) {
		name = settingsFile
		var updated yaml.Node
		if err := updated.Encode(next.settings()); err != nil {
			return err
		}
		patchSettings(d.document.Content[0], &updated)
		data, err = yaml.Marshal(&d.document)
		if err != nil {
			return err
		}
	}
	if !reflect.DeepEqual(d.Subscriptions, next.Subscriptions) {
		if name != "" {
			return badState
		}
		name = dbFile
		data, err = json.Marshal(next.Subscriptions)
		if err != nil {
			return err
		}
	}
	if d.CN.Slot != next.CN.Slot {
		if name != "" {
			return badState
		}
		name = slotFile
		data = []byte(next.CN.Slot + "\n")
	}
	if name == "" {
		return nil
	}
	// A large subscription may take time to validate. Check the target again
	// before replacing it, so edits made during validation are not discarded.
	path := filepath.Join(root, name)
	current, err := regular(path)
	if err != nil || sha256.Sum256(current) != d.digests[name] {
		return badState
	}
	return atomicStateFile(path, data)
}

// Reuse only byte-identical files left by a previous interrupted migration.
func installOnce(path string, data []byte) error {
	b, err := regular(path)
	if os.IsNotExist(err) {
		return atomicStateFile(path, data)
	}
	if err != nil || !bytes.Equal(b, data) {
		return badState
	}
	return nil
}

func initState(root string) error {
	settingsPath := filepath.Join(root, settingsFile)
	if _, err := os.Lstat(settingsPath); !os.IsNotExist(err) {
		_, err = readState(root)
		return err
	}
	path := filepath.Join(root, profileFile)
	backup := filepath.Join(root, backupFile)
	// Publish settings last. If the process stopped between replacing the
	// profile and publishing settings, only resume for the exact staged profile.
	pending := filepath.Join(root, ".settings.pending")
	raw, err := regular(path)
	if staged, e := regular(pending); e == nil && err == nil && bytes.HasPrefix(staged, profileStamp(raw)) {
		if _, err := readLayout(root, filepath.Base(pending)); err != nil {
			return err
		}
		return os.Rename(pending, settingsPath)
	} else if e != nil && !os.IsNotExist(e) {
		return e
	}
	var s rootState
	switch {
	case os.IsNotExist(err):
		if _, err := os.Lstat(backup); !os.IsNotExist(err) {
			return badState
		}
		s, err = projectedState(root, true)
	case err == nil:
		s, err = legacyState(raw)
		if err == nil {
			for _, sub := range []string{"backups", "backups/v0.9"} {
				if e := stateDir(filepath.Join(root, sub), true); e != nil {
					return e
				}
			}
			if e := installOnce(backup, raw); e != nil {
				return e
			}
		}
	default:
		return err
	}
	if err != nil {
		return err
	}
	for _, sub := range []string{"subscriptions", "runtime"} {
		if err := stateDir(filepath.Join(root, sub), true); err != nil {
			return err
		}
	}
	db, err := json.Marshal(s.Subscriptions)
	if err != nil {
		return err
	}
	initial := s.settings()
	tune := defaultTuning()
	initial.Tuning = &tune
	initial.IPv6 = new(bool)
	initial.Autostart = new(bool)
	*initial.Autostart = true
	initial.SharedDNS = new(bool)
	*initial.SharedDNS = true
	cfg, err := yaml.Marshal(initial)
	if err != nil {
		return err
	}
	const guide = `# Concord for Android · 模块设置。建议在 WebUI 修改；手改后请重启服务。
# 本文件含控制器密钥，请勿分享。无订阅时的分流规则和 DNS 请编辑 config.yaml。
# mode：tun、tproxy、redir 为透明接管；mixed 只提供本地代理端口，不按应用接管。
# apps.policy：all 接管全部应用，deny 排除名单内应用，allow 仅接管名单内应用。
# apps.packages 填应用包名，例如 [com.example.app]；空名单写 []，allow 至少需要一个包名。
# tuning：mode 为 inherit 跟随配置、off 关闭、gentle 温和回收、active 强保护（可能断连）。
# limit / margin 单位 MiB，0 自动或 64–4096；固定 limit 时 margin 应小于 limit 的 1/4。订阅 Smart 的 interval 30–3600 秒，tolerance 0–2000 毫秒。
# ipv6：默认 false，不透明接管 IPv6，Concord DNS 不返回 AAAA。系统 IPv6 仍可能直连。
# autostart：默认 true。关闭后开机不启动核心，仍可手动启动。
# shared-dns：默认 true。TUN/TProxy 按应用接管时，开启共享 DNS 会使用 redir-host，避免未接管应用收到假 IP。
# bypass：仅在 tproxy 模式下生效。ipv4 和 ipv6 分别控制国内 IP 绕过，true 开启，false 关闭。
`
	if err := installOnce(filepath.Join(root, dbFile), db); err != nil {
		return err
	}
	if err := installOnce(filepath.Join(root, slotFile), []byte(s.CN.Slot+"\n")); err != nil {
		return err
	}
	// Before v0.9 the stock profile referenced CN lists in every mode.
	// Upgrade only byte-identical factory templates, including v0.9.
	switch fmt.Sprintf("%x", sha256.Sum256([]byte(s.Profile))) {
	case "d53083212a4fbeafe5765cbd0763d77b08eb3018b3e49ff4274201f696c46fc4", // v0.9
		"d1b7ac7d51ad3394b7e7986bcd7de42deeb1af42500b496225154e58e9e6ec55",
		"5170fef70b478b8996d440525fb97b8e09c13af060e0662a3dab2a98ec8dbb00":
		s.Profile = defaultsYAML
	}
	profile := []byte(s.Profile)
	staged := append(profileStamp(profile), append([]byte(guide), cfg...)...)
	if err := atomicStateFile(pending, staged); err != nil {
		return err
	}
	if err := atomicStateFile(path, profile); err != nil {
		return err
	}
	return os.Rename(pending, settingsPath)
}

func profileStamp(profile []byte) []byte {
	return []byte(fmt.Sprintf("# Initial profile: %x\n", sha256.Sum256(profile)))
}
