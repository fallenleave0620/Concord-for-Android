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
	before := stateGet(t, root, "config.yaml")
	stateOK(t, "state-export", root, run)
	for k, v := range legacy {
		if stateGet(t, run, k) != v || stateGet(t, root, k) != v {
			t.Fatal(k)
		}
	}
	statePut(t, run, "mode", "mixed\n")
	stateOK(t, "state-save", root, run)
	s, err := readState(filepath.Join(root, "config.yaml"))
	if err != nil || s.Mode != "mixed" || s.Profile != legacy["profile.yaml"] || !reflect.DeepEqual(s.Subscriptions, db) {
		t.Fatal("lost subscription or profile data")
	}
	after := stateGet(t, root, "config.yaml")
	if after == before {
		t.Fatal("not saved")
	}
	statePut(t, run, "secret", "invalid")
	if runState([]string{"state-save", root, run}) == nil {
		t.Fatal("accepted bad snapshot")
	}
	stateOK(t, "state-init", root)
	if stateGet(t, root, "config.yaml") != after {
		t.Fatal("overwrote valid config")
	}
}

func TestStateStrict(t *testing.T) {
	root := t.TempDir()
	stateOK(t, "state-init", root)
	valid := stateGet(t, root, "config.yaml")
	s, err := readState(filepath.Join(root, "config.yaml"))
	if err != nil || s.Mode != "tun" || len(s.Secret) != 48 || s.Apps.Policy != "all" || s.CN.Flags != "00" || s.CN.Slot != "builtin" {
		t.Fatal("bad defaults")
	}
	for _, test := range [][2]string{
		{"schema: 1", "schema: 2"},
		{"mode: tun", "mode: bad"},
		{s.Secret, "bad"},
		{"policy: all", "policy: unknown"},
		{"packages: []", "packages: [bad/pkg]"},
		{"slot: builtin", "slot: unknown"},
		{"flags: \"00\"", "flags: \"02\""},
		{"items: {}", "items: {}\n    unknown: true"},
		{"policy: all", "policy: all\n    policy: deny"},
		{"mode: tun", "mode: tun\nmode: tun"},
		{"mode: tun", "unknown: true\nmode: tun"},
		{"schema: 1", "---\n{}\n---\nschema: 1"},
	} {
		bad := strings.Replace(valid, test[0], test[1], 1)
		if bad == valid {
			t.Fatal("fixture mismatch")
		}
		statePut(t, root, "config.yaml", bad)
		if runState([]string{"state-init", root}) == nil || stateGet(t, root, "config.yaml") != bad {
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
