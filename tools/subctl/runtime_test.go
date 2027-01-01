package main

import (
	"strings"
	"testing"

	"gopkg.in/yaml.v3"
)

func TestRuntimeView(t *testing.T) {
	data := []byte(`mixed-port: 7890 # PRIVATE
secret: PRIVATE
dns: {enable: true, ipv6: false, enhanced-mode: redir-host, listen: "127.0.0.1:1053", nameserver: ["https://PRIVATE"]}
tun: {enable: false, device: ccord0}
listeners: [{type: tproxy, port: "7893", udp: true, users: [PRIVATE]}]
proxies: [{name: PRIVATE, password: PRIVATE}]
proxy-providers: {PRIVATE: {url: PRIVATE}}
proxy-groups: [{type: smart, interval: 300, name: PRIVATE}]
rules: ["GEOSITE,cn,DIRECT", "DOMAIN,PRIVATE,Proxy"]
unknown: PRIVATE
`)
	got, err := runtimeView(data)
	if err != nil || strings.Contains(got, "PRIVATE") {
		t.Fatal("unsafe output or invalid view", err)
	}
	for _, want := range []string{"interval: 300", "GEOSITE,cn,DIRECT", "port: 7893", "127.0.0.1:1053", "ipv6: false", "proxies:", "proxy-providers:", "rules:"} {
		if !strings.Contains(got, want) {
			t.Fatal(want)
		}
	}
	for _, bad := range []string{"mixed-port: [", "mode: rule", string(data) + "---\nsecret: PRIVATE"} {
		if _, err := runtimeView([]byte(bad)); err == nil {
			t.Fatal("expected failure")
		}
	}
}

func TestRuntimeMihomo(t *testing.T) {
	data := []byte(`mixed-port: 7890
dns:
  nameserver: ["https://1.1.1.1/dns-query#Proxy", "https://dns.example.org/dns-query?token=PRIVATE#Proxy", "tls://8.8.8.8:853"]
  nameserver-policy:
    "+.cn": [https://dns.alidns.com/dns-query]
    "geosite:cn": 223.5.5.5
  proxy-server-nameserver-policy: {private.example: [223.5.5.5]}
  fallback: ["https://user:PRIVATE@dns.example.org/PRIVATE"]
  fake-ip-filter: ["+.lan"]
proxies: [{name: PRIVATE, type: vmess, server: private.example, uuid: PRIVATE, ws-opts: {path: /PRIVATE, headers: {Authorization: PRIVATE}}}]
proxy-providers: {PRIVATE: {type: http, url: "https://PRIVATE", interval: 600}}
proxy-groups: [{name: Proxy, type: select, proxies: [PRIVATE, DIRECT], use: [PRIVATE]}]
rules: ["DOMAIN-SUFFIX,example.org,PRIVATE", "MATCH,Proxy"]
`)
	got, err := runtimeView(data)
	var parsed object
	if err != nil || yaml.Unmarshal([]byte(got), &parsed) != nil {
		t.Fatal("invalid YAML")
	}
	for _, bad := range []string{"PRIVATE", "private.example", "-count:", "rule-types:", "first-smart-group"} {
		if strings.Contains(got, bad) {
			t.Fatal(bad)
		}
	}
	for _, want := range []string{"https://1.1.1.1/dns-query#Proxy", "https://dns.example.org/dns-query#Proxy", "tls://8.8.8.8:853", "https://dns.alidns.com/dns-query", "+.lan", "node-1.invalid", "DOMAIN-SUFFIX,example.org,Node-1", "MATCH,Proxy"} {
		if !strings.Contains(got, want) {
			t.Fatal(want)
		}
	}
	if strings.Index(got, "+.cn") >= strings.Index(got, "geosite:cn") || strings.Count(got, "Provider-1") != 2 || strings.Count(got, "Node-1") != 3 {
		t.Fatal("order or references")
	}
}

func TestRuntimeSensitiveContainers(t *testing.T) {
	got, err := runtimeView([]byte(`mixed-port: 7890
listeners: [{name: local, users: [{name: PRIVATE, password: PRIVATE}]}]
proxies: [{name: proxyA, server: 192.0.2.1, type: ss, password: 123456}]
dns: {nameserver: [192.0.2.1, "192.0.2.2:PRIVATE", "rcode:PRIVATE", "192.0.2.2:53"]}
`))
	if err != nil || strings.Contains(got, "PRIVATE") || strings.Contains(got, "192.0.2.1") || strings.Contains(got, "123456") || !strings.Contains(got, "192.0.2.2:53") {
		t.Fatal("invalid redaction", err)
	}
}
