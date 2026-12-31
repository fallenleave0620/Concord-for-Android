package main

import (
	"strings"
	"testing"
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
	for _, want := range []string{"interval: 300", "GEOSITE: 1", "port: 7893", "127.0.0.1:1053", "ipv6: false", "static-proxy-count: 1", "provider-count: 1", "rule-count: 2"} {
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
