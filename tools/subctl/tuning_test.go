package main

import (
	"encoding/base64"
	"encoding/json"
	"path/filepath"
	"strings"
	"testing"

	"gopkg.in/yaml.v3"
)

func TestTuningLegacy(t *testing.T) {
	root := t.TempDir()
	run := filepath.Join(root, "runtime")
	stateOK(t, "state-init", root)
	d, e := readState(root)
	if e != nil || d.tuning != defaultTuning() {
		t.Fatal("bad defaults", e)
	}
	cfg, _ := yaml.Marshal(d.settings())
	statePut(t, root, settingsFile, "# keep me\n"+string(cfg))
	before := stateGet(t, root, profileFile)
	old, err := runTuning([]string{"tune-get", root})
	if err != nil || old != defaultTuning() {
		t.Fatal("legacy", err)
	}
	v := tuning{"gentle", 512, 128, 600, 50}
	if v.valid() {
		t.Fatal("unreachable resume threshold")
	}
	v.Margin = 64
	b, _ := json.Marshal(v)
	if _, err := runTuning([]string{"tune-set", root, base64.StdEncoding.EncodeToString(b)}); err != nil {
		t.Fatal(err)
	}
	stateOK(t, "state-export", root, run)
	if stateGet(t, run, tuningFile) != string(b) {
		t.Fatal("snapshot mismatch")
	}
	statePut(t, run, "mode", "mixed\n")
	stateOK(t, "state-save", root, run)
	got, e := runTuning([]string{"tune-get", root})
	if e != nil || got != v || !strings.Contains(stateGet(t, root, settingsFile), "# keep me") || before != stateGet(t, root, profileFile) {
		t.Fatal("lost tuning, comment or profile", e)
	}
	statePut(t, root, settingsFile, string(cfg)+"tuning: {mode: gentle, interval: 60}\n")
	got, e = runTuning([]string{"tune-get", root})
	if e != nil || got.Interval != 60 || got.Mode != "gentle" {
		t.Fatal("partial", e)
	}
	statePut(t, root, settingsFile, string(cfg)+"tuning: {limit: 10}\n")
	if _, e = readState(root); e == nil {
		t.Fatal("invalid settings accepted")
	}
}

func TestTuningStrict(t *testing.T) {
	b, _ := json.Marshal(tuning{"off", 0, 4096, 30, 2000})
	if _, err := decodeTuning(b); err != nil {
		t.Fatal(err)
	}
	for _, bad := range []string{"{}", string(b) + "{}", strings.Replace(string(b), "off", "invalid", 1), strings.Replace(string(b), "4096", "4097", 1), strings.Replace(string(b), "4096", "63", 1), strings.Replace(string(b), "4096", "null", 1), strings.Replace(string(b), "30", "29", 1), strings.Replace(string(b), "2000", "2001", 1), strings.Replace(string(b), "mode", "Mode", 1), strings.Replace(string(b), "{", `{"limit":0,`, 1)} {
		if _, err := decodeTuning([]byte(bad)); err == nil {
			t.Errorf("accepted %s", bad)
		}
	}
}

func TestTuningRender(t *testing.T) {
	const src = `dns:
  nameserver-policy:
    z: &first [a, b] # comment
    a: *first
memory-limit: 1
proxy-groups:
  - {name: manual, type: select, interval: 20}
  - {name: region, type: smart, interval: 60}
  - {name: all, type: smart}
`
	for _, mode := range []string{"inherit", "off", "gentle", "active"} {
		for _, aggregate := range []bool{false, true} {
			v := tuning{mode, 4096, 256, 900, 25}
			out, err := v.apply(src, aggregate)
			if err != nil {
				t.Fatal(err)
			}
			if !strings.Contains(out, "# comment") || !strings.Contains(out, "*first") || strings.Index(out, "z: ") > strings.Index(out, "a: ") {
				t.Fatal(out)
			}
			var result object
			if err := yaml.Unmarshal([]byte(out), &result); err != nil {
				t.Fatal(err)
			}
			if mode == "inherit" {
				if result["memory-limit"] != 1 {
					t.Fatal(out)
				}
			} else {
				limit, margin := int64(0), 0
				if mode != "off" {
					limit = 4096 << 20
					margin = 256 << 20
				}
				if int64(result["memory-limit"].(int)) != limit || result["memory-safety-margin"] != margin || result["memory-report-only"] != (mode == "gentle") || result["memory-watchdog"] != (mode != "off") {
					t.Fatal(out)
				}
			}
			for i, g := range arr(result["proxy-groups"]) {
				group := obj(g)
				if i == 0 {
					if group["interval"] != 20 {
						t.Fatal(out)
					}
				} else if aggregate {
					if group["interval"] != 900 || group["tolerance"] != 25 {
						t.Fatal(out)
					}
				} else if group["tolerance"] != nil {
					t.Fatal(out)
				}
			}
		}
	}
}
