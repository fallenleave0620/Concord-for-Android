package main

import (
	"reflect"
	"regexp"
	"strings"
	"testing"
)

func TestAggregation(t *testing.T) {
	a := Profile{Options: Options{Name: "日本机场"}, Raw: `proxies:
 - {name: 香港01, server: hk.example, type: socks5, port: 80}
 - {name: TW-01, server: tw.example, type: socks5, port: 80}
 - {name: JP2, server: jp.example, type: socks5, port: 80}
dns:
 nameserver: [10.0.0.1]
 nameserver-policy: {"+.foo": 10.0.0.1, "+.bar": 10.0.0.1}
 proxy-server-nameserver: [10.0.0.4]
 fake-ip-filter: [a.example]
rules: [MATCH]`}
	b := Profile{Options: Options{Name: "B", Override: true, Servers: "9.9.9.9"}, Raw: `proxies:
 - {name: 香港01, server: b.example, type: socks5, port: 80}
 - {name: us01, server: us.example, type: socks5, port: 80}
 - {name: 新加坡, server: sg.example, type: socks5, port: 80}
 - {name: 澳洲, server: au.example, type: socks5, port: 80}
dns:
 nameserver: [10.0.0.2]
 nameserver-policy: {"+.foo": 10.0.0.2, "+.onlyb": 10.0.0.3}
 fake-ip-filter: [b.example]
rules: [MATCH]`}
	db := DB{Items: map[string]Profile{"1": a, "2": b}}
	db.primary()
	body := aggregate(db)
	out := parse(body)
	d := dnsOf(out)
	pol := obj(d["proxy-server-nameserver-policy"])
	if db.Active != "1" || len(arr(out["proxies"])) != 7 || len(arr(d["fake-ip-filter"])) != 2 || arr(pol["hk.example"])[0] != "10.0.0.4" || arr(pol["b.example"])[0] != "9.9.9.9" || obj(d["nameserver-policy"])["+.foo"] != "10.0.0.1" || strings.Index(body, "+.foo") > strings.Index(body, "+.bar") {
		t.Fatal(body)
	}
	groups := arr(out["proxy-groups"])
	sel := obj(groups[0])
	if len(groups) != 7 || sel["type"] != "select" || sel["name"] != "Proxy" || !reflect.DeepEqual(sel["proxies"], []any{"香港", "台湾", "日本", "美国", "新加坡", "其他地区", "DIRECT"}) {
		t.Fatal(body)
	}
	for i, g := range groups[1:] {
		m := obj(g)
		if m["type"] != "smart" || m["name"] != regions[i] || len(arr(m["proxies"])) != 1+map[int]int{0: 1}[i] {
			t.Fatal(body)
		}
	}
	db.Active = "2"
	out = parse(aggregate(db))
	if obj(dnsOf(out)["nameserver-policy"])["+.foo"] != "10.0.0.2" || len(arr(out["proxies"])) != 7 {
		t.Fatal(out)
	}
	delete(db.Items, "2")
	db.primary()
	if db.Active != "1" {
		t.Fatal(db.Active)
	}
}
func TestProviders(t *testing.T) {
	p := Profile{Options: Options{Name: "A"}, Raw: `proxy-providers:
  Test: {type: http, url: https://example.invalid/sub, override: {additional-prefix: old}}
rules: [MATCH]`}
	o := parse(aggregate(DB{Items: map[string]Profile{"a": p, "b": p}}))
	if len(obj(o["proxy-providers"])) != 2 {
		t.Fatal(o)
	}
	for i, n := range []string{"HK1", "TW-01", "🇯🇵", "美国", "SG02", "AU"} {
		count := 0
		for j, v := range arr(o["proxy-groups"])[1:7] {
			g := obj(v)
			s := "[S1P1] " + n
			ex := str(g["exclude-filter"])
			if regexp.MustCompile(str(g["filter"])).MatchString(s) && (ex == "" || !regexp.MustCompile(ex).MatchString(s)) {
				count++
				if i != j {
					t.Fatal(n, g)
				}
			}
		}
		if count != 1 {
			t.Fatal(n, count)
		}
	}
}
