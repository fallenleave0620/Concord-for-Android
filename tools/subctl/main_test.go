package main

import (
	"reflect"
	"strings"
	"testing"
)

const sample = `mixed-port: 9999
external-controller: 0.0.0.0:8888
secret: sample
proxies: []
rules: [MATCH]
hosts: {test.example: 10.0.0.1}
dns:
  enable: true
  enhanced-mode: fake-ip
  nameserver: [10.1.2.3]
  proxy-server-nameserver: [10.20.1.3]
  nameserver-policy: {"+.internal": 10.20.1.5}
  proxy-server-nameserver-policy: {"+.nodes": 10.10.1.1}
  fake-ip-filter: ["+.private"]
  fake-ip-filter-mode: blacklist
  listen: 0.0.0.0:53
`

func TestModuleDNS(t *testing.T) {
	p := Profile{Raw: sample, Options: Options{Override: true, ModuleDNS: true, Mode: "fake-ip", Servers: "9.9.9.9", DropPolicy: true}}
	if !reflect.DeepEqual(dnsOf(parse(compose(p, "a"))), dnsOf(defaults())) || fakeMode(p, originalDNS(p)) {
		t.Fatal("module DNS must replace both subscription DNS and manual overrides")
	}
	p.ModuleDNS = false
	if !strings.Contains(compose(p, "a"), "9.9.9.9") {
		t.Fatal("manual override was not preserved")
	}
	p.Override, p.ModuleDNS = false, true
	if !strings.Contains(compose(p, "a"), "10.1.2.3") {
		t.Fatal("disabled override must use subscription DNS")
	}
}

func TestPreserve(t *testing.T) {
	p := Profile{Raw: sample}
	raw := originalDNS(p)
	raw["listen"] = "127.0.0.1:1053"
	body := compose(p, "a")
	if strings.Contains(body, "0.0.0.0") || strings.Contains(body, "secret:") || !reflect.DeepEqual(raw, dnsOf(parse(body))) {
		t.Fatal(body)
	}
	p.Override = true
	p.Servers = "1.1.1.1"
	p.Mode = "redir-host"
	raw["nameserver"] = []any{"1.1.1.1"}
	raw["enhanced-mode"] = "redir-host"
	if !reflect.DeepEqual(raw, dnsOf(parse(compose(p, "a")))) {
		t.Fatal("policy lost")
	}
	p.DropProxy = true
	p.DropFilter = true
	p.DropPolicy = true
	d := dnsOf(parse(compose(p, "a")))
	for _, k := range strings.Fields("nameserver-policy proxy-server-nameserver proxy-server-nameserver-policy fake-ip-filter fake-ip-filter-mode") {
		if d[k] != nil {
			t.Fatal(k)
		}
	}
	p.Override = false
	if compose(p, "a") != body {
		t.Fatal("reset failed")
	}
	p.Raw = "proxies: []\nrules: []"
	if dnsOf(parse(compose(p, "a")))["enhanced-mode"] != "redir-host" {
		t.Fatal("fallback")
	}
}
func TestOrder(t *testing.T) {
	p := Profile{Raw: strings.Replace(sample, "+.internal\"", "+.z.internal\": 10.2.3.4, \"+.internal\"", 1)}
	p.Override = true
	p.Servers = "9.9.9.9"
	body := compose(p, "a")
	if !strings.Contains(body, "+.z.internal") || strings.Index(body, "+.z.internal") > strings.Index(body, "+.internal") {
		t.Fatal(body)
	}
}
