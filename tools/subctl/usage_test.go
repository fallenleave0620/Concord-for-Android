package main

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestResponseUsage(t *testing.T) {
	const chain = "HTTP/1.1 200 Connection established\r\n\r\nHTTP/2 302\r\nSubscription-Userinfo: total=100\r\nLocation: https://example.invalid/private\r\n\r\nHTTP/2 200\r\n"
	for _, tc := range []struct{ header, want string }{
		{"", `null`},
		{"upload=0; download=0; total=0; expire=0", `{"used":0}`},
		{"upload=3; DOWNLOAD = 4 ; total=12; expire=2000000000", `{"used":7,"total":12,"expire":2000000000}`},
		{"download=12; total=15; expire=-1", `{"total":15}`},
		{"upload=9223372036854775807; download=1; total=NaN; expire=999999999999999", `null`},
	} {
		body, u := response([]byte(chain + "subscription-userinfo: " + tc.header + "\r\n\r\nproxies: []"))
		b, err := json.Marshal(u)
		if string(body) != "proxies: []" || err != nil || string(b) != tc.want {
			t.Errorf("header %q: %s, %s", tc.header, body, b)
		}
	}
	if !validAgent("My Client/2") || validAgent("agent\r\nheader") || validAgent(strings.Repeat("x", 257)) {
		t.Fatal("unexpected User-Agent validation")
	}
}

func TestSubscriptionExclusions(t *testing.T) {
	p := Profile{Options: Options{Name: "A", URL: "https://example.invalid/private", Exclude: "a.b，TEST\nfoo`bar"}, Raw: `proxies: [{name: axb}, {name: A.B}, {name: 剩余流量}]
proxy-providers:
  local: {type: inline, payload: [{name: HK}, {name: test01}]}
  online: {type: http, url: https://example.invalid/provider, exclude-filter: old}
rules: []`}
	item := listItem(p)
	if item["count"] != 2 || item["settings"].(Options).URL != "" {
		t.Fatal("incorrect static count or URL not redacted")
	}
	out := parse(aggregate(DB{Items: map[string]Profile{"a": p}}))
	nodes := arr(out["proxies"])
	if len(nodes) != 1 || !strings.HasSuffix(str(obj(nodes[0])["name"]), " axb") {
		t.Fatal("keyword must match literally")
	}
	for _, raw := range obj(out["proxy-providers"]) {
		pr := obj(raw)
		pattern := str(pr["exclude-filter"])
		if pr["type"] == "inline" && len(arr(pr["payload"])) != 1 {
			t.Fatal("inline provider not filtered")
		}
		if pr["type"] == "http" && (!strings.HasPrefix(pattern, "old`") || strings.Count(pattern, "`") != 2 || !strings.Contains(pattern, `a\.b`)) {
			t.Fatal("provider exclusions lost or not escaped")
		}
	}
}
