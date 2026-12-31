package main

import (
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
)

func statePut(t *testing.T, dir, name, text string) {
	t.Helper()
	if err := os.WriteFile(filepath.Join(dir, name), []byte(text), 0600); err != nil {
		t.Fatal(err)
	}
}
func stateGet(t *testing.T, dir, name string) string {
	t.Helper()
	p := filepath.Join(dir, name)
	b, err := os.ReadFile(p)
	if err != nil {
		t.Fatal(err)
	}
	if st, err := os.Stat(p); err != nil || st.Mode().Perm() != 0600 {
		t.Fatalf("bad permissions: %s", name)
	}
	return string(b)
}
func stateOK(t *testing.T, args ...string) {
	t.Helper()
	if err := runState(args); err != nil {
		t.Fatal(args[0], err)
	}
}

func TestStateMigration(t *testing.T) {
	root, run := t.TempDir(), t.TempDir()
	raw := `# original
dns:
  nameserver-policy:
    z.example: 10.0.0.1
    a.example: 10.0.0.2
  nameserver: [192.168.1.1]`
	db := DB{Active: "21", Items: map[string]Profile{
		"21": {Options: Options{Name: "private", URL: "https://example.invalid/token", Direct: "10.0.0.1", Override: true}, Raw: raw},
		"11": {Options: Options{Name: "second", URL: "https://example.invalid/other"}, Raw: "dns: {nameserver: [10.0.0.3]}"},
	}}
	b, err := json.Marshal(db)
	if err != nil {
		t.Fatal(err)
	}
	legacy := map[string]string{"secret": strings.Repeat("a", 48) + "\n", "mode": "redir\n", "apps": "allow\nz.last\na.first\n", "cn.state": "10 b\n", "subs.json": string(b), "profile.yaml": strings.ReplaceAll(raw, "\n", "\r\n")}
	for k, v := range legacy {
		statePut(t, root, k, v)
	}
	stateOK(t, "state-init", root)
	before := stateGet(t, root, settingsFile)
	stateOK(t, "state-export", root, run)
	for k, v := range legacy {
		if stateGet(t, run, k) != v || stateGet(t, root, k) != v {
			t.Fatal(k)
		}
	}
	statePut(t, run, "mode", "mixed\n")
	stateOK(t, "state-save", root, run)
	s, err := readState(root)
	if err != nil || s.Mode != "mixed" || s.Profile != legacy["profile.yaml"] || !reflect.DeepEqual(s.Subscriptions, db) {
		t.Fatal("lost subscription or profile data")
	}
	after := stateGet(t, root, settingsFile)
	if after == before {
		t.Fatal("not saved")
	}
	statePut(t, run, "secret", "invalid")
	if runState([]string{"state-save", root, run}) == nil {
		t.Fatal("accepted bad snapshot")
	}
	stateOK(t, "state-init", root)
	if stateGet(t, root, settingsFile) != after {
		t.Fatal("overwrote valid config")
	}
}

func TestStateStrict(t *testing.T) {
	root := t.TempDir()
	stateOK(t, "state-init", root)
	valid := stateGet(t, root, settingsFile)
	s, err := readState(root)
	if err != nil || s.Mode != "tun" || len(s.Secret) != 48 || s.Apps.Policy != "all" || s.CN.Flags != "00" || s.CN.Slot != "builtin" {
		t.Fatal("bad defaults")
	}
	for _, test := range [][2]string{
		{"ipv6: false", "ipv6: 0"},
		{"mode: tun", "mode: bad"},
		{s.Secret, "bad"},
		{"policy: all", "policy: unknown"},
		{"packages: []", "packages: [bad/pkg]"},
		{"ipv4: false", "ipv4: yes"},
		{"ipv4: false", ""},
		{"ipv6: false", "ipv6: \"false\""},
		{"policy: all", "policy: all\n    policy: deny"},
		{"mode: tun", "mode: tun\nmode: tun"},
		{"mode: tun", "unknown: true\nmode: tun"},
		{"mode: tun", "---\n{}\n---\nmode: tun"},
	} {
		bad := strings.Replace(valid, test[0], test[1], 1)
		if bad == valid {
			t.Fatal("fixture mismatch")
		}
		statePut(t, root, settingsFile, bad)
		if runState([]string{"state-init", root}) == nil || stateGet(t, root, settingsFile) != bad {
			t.Errorf("invalid config accepted or overwritten: %s", strings.Split(test[1], ":")[0])
		}
	}
	if runState([]string{"state-init", "relative"}) == nil || runState([]string{"state-save", root, "relative"}) == nil {
		t.Fatal("relative path")
	}
}

func TestStateFailurePrivate(t *testing.T) {
	if root := os.Getenv("CONCORD_STATE_TEST_ROOT"); root != "" {
		stateCommand([]string{"state-init", root})
		return
	}
	root := t.TempDir()
	key := strings.Repeat("f", 48)
	link := "https://example.invalid/do-not-print"
	statePut(t, root, "mode", "bad")
	if runState([]string{"state-init", root}) == nil || stateGet(t, root, "mode") != "bad" {
		t.Fatal("bad migration")
	}
	if _, err := os.Stat(filepath.Join(root, "config.yaml")); !os.IsNotExist(err) {
		t.Fatal("published invalid state")
	}
	statePut(t, root, "config.yaml", "secret: "+key+"\nunknown: "+link+"\n")
	c := exec.Command(os.Args[0], "-test.run=^TestStateFailurePrivate$")
	c.Env = append(os.Environ(), "CONCORD_STATE_TEST_ROOT="+root)
	b, err := c.CombinedOutput()
	if err == nil || !strings.Contains(string(b), "配置无效") || strings.Contains(string(b), key) || strings.Contains(string(b), link) {
		t.Fatal("failure diagnostics not sanitized")
	}
}

func TestUnifiedMigration(t *testing.T) {
	root, run := t.TempDir(), t.TempDir()
	legacy := `# legacy comment
schema: 1
mode: tproxy
secret: "123456789012345678901234567890123456789012345678"
apps: {policy: deny, packages: [org.test]}
cn: {flags: "01", slot: a}
profile: "# 配置\r\nmode: rule"
subscriptions:
    active: first
    items:
        first:
            options: {name: test, url: "https://example.invalid/sub", override: true}
            raw: "# Remote\ndns: {}"
`
	statePut(t, root, profileFile, legacy)
	stateOK(t, "state-init", root)
	stateOK(t, "state-init", root)
	stateOK(t, "state-export", root, run)
	if stateGet(t, root, backupFile) != legacy || stateGet(t, root, profileFile) != "# 配置\r\nmode: rule" || stateGet(t, run, "profile.yaml") != stateGet(t, root, profileFile) {
		t.Fatal("backup or profile changed")
	}
	if stateGet(t, run, "cn.state") != "01 a\n" || stateGet(t, run, "apps") != "deny\norg.test\n" || stateGet(t, run, "mode") != "tproxy\n" {
		t.Fatal("bad snapshot")
	}
	var db DB
	if json.Unmarshal([]byte(stateGet(t, root, dbFile)), &db) != nil || !db.Items[db.Active].Override || db.Items[db.Active].Raw != "# Remote\ndns: {}" {
		t.Fatal("bad subscriptions")
	}
	settings := stateGet(t, root, settingsFile)
	if strings.Contains(settings, "slot:") || strings.Contains(settings, "example.invalid") || !strings.Contains(settings, "ipv6: true") {
		t.Fatal("split incorrect")
	}
	statePut(t, run, "cn.state", "01 b\n")
	stateOK(t, "state-save", root, run)
	if stateGet(t, root, slotFile) != "b\n" || stateGet(t, root, settingsFile) != settings {
		t.Fatal("slot update")
	}
	stateOK(t, "state-export", root, run)
	statePut(t, run, "subs.json", `{"Items":{}}`)
	stateOK(t, "state-save", root, run)
	stateOK(t, "state-export", root, run)
	if stateGet(t, run, "cn.state") != "01 b\n" || stateGet(t, root, backupFile) != legacy || stateGet(t, root, settingsFile) != settings || strings.Contains(stateGet(t, root, dbFile), "example.invalid") {
		t.Fatal("subscription update")
	}
	statePut(t, root, profileFile, legacy)
	if err := os.Rename(filepath.Join(root, settingsFile), filepath.Join(root, ".settings.pending")); err != nil {
		t.Fatal(err)
	}
	statePut(t, root, backupFile, "other backup")
	if runState([]string{"state-init", root}) == nil || stateGet(t, root, backupFile) != "other backup" || stateGet(t, root, profileFile) != legacy {
		t.Fatal("overwrote conflicting backup")
	}
}

func TestStateManualEdits(t *testing.T) {
	root, run := t.TempDir(), t.TempDir()
	stateOK(t, "state-init", root)
	if stateGet(t, root, profileFile) != defaultsYAML {
		t.Fatal("not template")
	}
	stateOK(t, "state-export", root, run)
	edited := "# edited\r\nmode: global\r\n"
	statePut(t, root, profileFile, edited)
	statePut(t, run, "mode", "redir\n")
	if runState([]string{"state-save", root, run}) == nil || stateGet(t, root, profileFile) != edited {
		t.Fatal("stale snapshot")
	}
	manual := strings.Replace(stateGet(t, root, settingsFile), "mode: tun", "mode: redir # manual", 1)
	statePut(t, root, settingsFile, manual)
	stateOK(t, "state-export", root, run)
	statePut(t, run, "apps", "deny\norg.test\n")
	stateOK(t, "state-save", root, run)
	stateOK(t, "state-export", root, run)
	if !strings.Contains(stateGet(t, root, settingsFile), "# manual") || stateGet(t, run, "mode") != "redir\n" || stateGet(t, run, "apps") != "deny\norg.test\n" || stateGet(t, root, profileFile) != edited {
		t.Fatal("lost user edits")
	}
	statePut(t, run, "cn.state", "10 builtin\n")
	stateOK(t, "state-save", root, run)
	stateOK(t, "state-export", root, run)
	if stateGet(t, run, "cn.state") != "10 builtin\n" {
		t.Fatal("bad flags")
	}
}

func TestInitRecovery(t *testing.T) {
	root := t.TempDir()
	stateOK(t, "state-init", root)
	original := stateGet(t, root, settingsFile)
	if err := os.Rename(filepath.Join(root, settingsFile), filepath.Join(root, ".settings.pending")); err != nil {
		t.Fatal(err)
	}
	stateOK(t, "state-init", root)
	if stateGet(t, root, settingsFile) != original {
		t.Fatal("regenerated settings")
	}
	if err := os.Remove(filepath.Join(root, dbFile)); err != nil {
		t.Fatal(err)
	}
	if runState([]string{"state-init", root}) == nil || stateGet(t, root, settingsFile) != original {
		t.Fatal("reset partial state")
	}
}
