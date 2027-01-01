package main

import (
	"strings"
	"testing"

	"gopkg.in/yaml.v3"
)

func TestLocalProfileOwnership(t *testing.T) {
	for _, raw := range []string{`"secret": value`, `  tun: {enable: true}`, `{"mixed-port": 7891}`, "base: &base {external-controller: localhost}\n<<: *base", "mode: rule\nmode: global", "mode: rule\n---\nport: 1234"} {
		if validLocalProfile([]byte(raw)) {
			t.Errorf("accepted %q", raw)
		}
	}
	for _, raw := range []string{defaultsYAML, "defaults: &dns {listen: localhost}\ndns: *dns", "proxies: [{name: test, port: 443}]"} {
		if !validLocalProfile([]byte(raw)) {
			t.Errorf("rejected %q", raw)
		}
	}
}

func TestIPv6Override(t *testing.T) {
	for _, body := range []string{defaultsYAML, "ipv6: true\ndns: {ipv6: true, nameserver: [10.0.0.1]}", "other: &local {ipv6: true, nameserver: [10.0.0.1]}\ndns: *local", "mode: rule"} {
		for _, enabled := range []bool{false, true} {
			rendered, err := applyIPv6(body, enabled)
			if err != nil {
				t.Fatal(err)
			}
			var got struct {
				IPv6 bool
				DNS  struct {
					IPv6       bool
					Nameserver []string
				}
			}
			if yaml.Unmarshal([]byte(rendered), &got) != nil || got.IPv6 != enabled || got.DNS.IPv6 != enabled {
				t.Fatal(rendered)
			}
			if strings.Contains(body, "10.0.0.1") && (len(got.DNS.Nameserver) != 1 || got.DNS.Nameserver[0] != "10.0.0.1") {
				t.Fatal("lost DNS")
			}
		}
	}
	if _, err := applyIPv6("mode: rule\n---\nipv6: true", false); err == nil {
		t.Fatal("multi-document input accepted")
	}
	old := strings.ReplaceAll(defaultsYAML, "ipv6: false", "ipv6: true")
	if !stockProfile(old) || stockProfile(old+"# custom\n") {
		t.Fatal("legacy defaults detection")
	}
}

func TestIPv6Legacy(t *testing.T) {
	root := t.TempDir()
	stateOK(t, "state-init", root)
	old := strings.Replace(stateGet(t, root, settingsFile), "\nipv6: false\n", "\n", 1)
	statePut(t, root, settingsFile, old)
	d, err := readState(root)
	if err != nil || d.ipv6 {
		t.Fatal("legacy default")
	}
	if err := runIPv6([]string{"ipv6-set", root, "true"}); err != nil {
		t.Fatal(err)
	}
	d, err = readState(root)
	if err != nil || !d.ipv6 {
		t.Fatal("toggle")
	}
	statePut(t, root, settingsFile, old+"\nipv6: yes\n")
	if _, err = readState(root); err == nil {
		t.Fatal("ambiguous flag accepted")
	}
}
