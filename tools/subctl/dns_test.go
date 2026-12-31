package main

import (
	"reflect"
	"strings"
	"testing"
)

func TestDNSShareState(t *testing.T) {
	root, run := t.TempDir(), t.TempDir()
	stateOK(t, "state-init", root)
	old := strings.Replace(stateGet(t, root, settingsFile), "shared-dns: false\n", "", 1)
	statePut(t, root, settingsFile, old)
	stateOK(t, "state-export", root, run)
	if stateGet(t, run, "shared-dns") != "false\n" {
		t.Fatal("legacy default")
	}
	for _, v := range []string{"true", "false"} {
		if err := runDNSShare([]string{"dns-share-set", root, v}); err != nil {
			t.Fatal(err)
		}
		stateOK(t, "state-export", root, run)
		if stateGet(t, run, "shared-dns") != v+"\n" || stateGet(t, run, "ipv6") != "false\n" {
			t.Fatal("wrong DNS/IPv6 switch")
		}
	}
	if runDNSShare([]string{"dns-share-set", root, "1"}) == nil {
		t.Fatal("ambiguous value accepted")
	}
	for _, v := range []string{"yes", "1", "\"true\"", "null"} {
		statePut(t, root, settingsFile, old+"\nshared-dns: "+v+"\n")
		if _, err := readState(root); err == nil {
			t.Fatal(v)
		}
	}
}

func TestDNSRuntime(t *testing.T) {
	t.Chdir(t.TempDir())
	statePut(t, ".", "ipv6", "true\n")
	profile := `base: &private
  enable: false
  listen: 0.0.0.0:53
  nameserver: [10.1.1.1]
  enhanced-mode: fake-ip
  nameserver-policy: {z.example: 10.0.0.2, a.example: 10.0.0.3}
dns: *private`
	for _, mode := range []string{"tun", "tproxy", "redir", "mixed"} {
		for _, shared := range []string{"true", "false"} {
			statePut(t, ".", "shared-dns", shared+"\n")
			for _, policy := range []string{"allow", "deny", "all"} {
				statePut(t, ".", "apps", policy+"\ncom.example.app\n")
				out, err := renderNetwork(profile, mode)
				if err != nil {
					t.Fatal(err)
				}
				want := dnsOf(parse(profile))
				want["ipv6"] = true
				if mode == "tun" || mode == "tproxy" {
					want["enable"], want["listen"] = true, "127.0.0.1:1053"
					if shared == "true" && policy != "all" {
						want["enhanced-mode"] = "redir-host"
					}
				}
				if !reflect.DeepEqual(dnsOf(parse(out)), want) || strings.Index(out, "z.example") > strings.Index(out, "a.example") {
					t.Fatal(mode, shared, policy, out)
				}
			}
		}
	}
}

func TestDNSLoop(t *testing.T) {
	t.Chdir(t.TempDir())
	for _, server := range []string{"127.0.0.1:1053", "udp://127.0.0.2:1053#DIRECT", "tcp://[::1]:1053", "[::ffff:127.0.0.1]:1053", "https://localhost:1053/dns-query"} {
		for _, key := range []string{"nameserver", "fallback", "default-nameserver", "direct-nameserver", "proxy-server-nameserver", "nameserver-policy", "proxy-server-nameserver-policy"} {
			value := "[\"" + server + "\"]"
			if strings.HasSuffix(key, "-policy") {
				value = "{example.org: " + value + "}"
			}
			if _, err := renderNetwork("base: &base {"+key+": "+value+"}\ndns: *base", "tun"); err == nil {
				t.Fatal(key, server)
			}
		}
	}
	out, err := renderNetwork("dns: {enable: false, default-nameserver: [10.0.0.2:1053, 127.0.0.1:5353]}", "tproxy")
	if err != nil || !reflect.DeepEqual(dnsOf(parse(out))["nameserver"], []any{"10.0.0.2:1053", "127.0.0.1:5353"}) {
		t.Fatal(err, out)
	}
}

func TestDNSNodeBootstrap(t *testing.T) {
	p := Profile{Options: Options{Name: "A"}, Raw: `proxies: [{name: HK, server: a.example, type: socks5, port: 443}]
rules: [MATCH]
dns:
  nameserver: ["https://1.1.1.1/dns-query#Proxy&h3=true"]
  nameserver-policy: {a.example: "https://1.1.1.1/dns-query#Proxy", b.example: 10.0.0.5}
  direct-nameserver: [10.0.0.4]`}
	for _, want := range []string{"10.0.0.4", "10.0.0.9"} {
		d := dnsOf(parse(aggregate(DB{Items: map[string]Profile{"1": p}})))
		policy := obj(d["proxy-server-nameserver-policy"])
		if want == "10.0.0.4" && policy["b.example"] != "10.0.0.5" {
			t.Fatal("private policy lost")
		}
		if arr(policy["a.example"])[0] != want || arr(d["proxy-server-nameserver"])[0] != want || !strings.Contains(str(arr(d["nameserver"])[0]), "#Proxy") {
			t.Fatal(d)
		}
		p.Raw += "\n  proxy-server-nameserver: [10.0.0.9]"
	}
}
