package main

import (
	"os"
	"reflect"
	"strings"
	"testing"
)

func TestDefaultRouting(t *testing.T) {
	b, e := os.ReadFile("../../concord/defaults/config.yaml")
	if e != nil || string(b) != defaultsYAML {
		t.Fatal("template drift", e)
	}
	p := Profile{Options: Options{Name: "我的订阅"}, Raw: `proxies:
 - {name: 剩余流量, type: socks5, server: hk.example, port: 443}
 - {name: HK01, type: socks5, server: hk.example, port: 443}
 - {name: HK Website, type: socks5, server: ad.example, port: 443}
proxy-providers:
  foo: {type: http, url: https://example.invalid/test, exclude-filter: old}
  bar: {type: inline, payload: [{name: TRAFFIC, server: junk.example}, {name: US1, server: us.example}]}
rules: [MATCH]`}
	o := parse(aggregate(DB{Items: map[string]Profile{"a": p}}))
	d := dnsOf(o)
	if len(arr(o["proxies"])) != 1 || str(obj(arr(o["proxies"])[0])["name"]) != "[1·我的订阅] HK01" {
		t.Fatal(o["proxies"])
	}
	for _, word := range strings.Split("剩余|到期|到期 间|官网|EXPIREat|流量|重置|订阅|traffic|eXpiRe|weBsite", "|") {
		if !notice.MatchString("HK " + word + " - 09") {
			t.Fatal(word)
		}
	}
	for _, raw := range obj(o["proxy-providers"]) {
		pr := obj(raw)
		ex := str(pr["exclude-filter"])
		if !strings.Contains(ex, noticePattern) || pr["type"] == "http" && !strings.HasPrefix(ex, "old`") || pr["type"] == "inline" && len(arr(pr["payload"])) != 1 {
			t.Fatal(pr)
		}
	}
	if !reflect.DeepEqual(o["rules"], defaults()["rules"]) || len(obj(o["rule-providers"])) != 0 {
		t.Fatal(o["rules"])
	}
	for _, k := range []string{"default-nameserver", "nameserver", "direct-nameserver", "proxy-server-nameserver"} {
		if len(arr(d[k])) < 1 {
			t.Fatal(k)
		}
		for _, v := range arr(d[k]) {
			if !strings.HasPrefix(str(v), "https://") {
				t.Fatal(v)
			}
		}
	}
	if len(arr(obj(d["nameserver-policy"])["geosite:cn"])) != 2 {
		t.Fatal(d)
	}
	if strings.Contains(aggregate(DB{Items: map[string]Profile{"a": p}}), "ad.example") {
		t.Fatal("metadata leaked")
	}
}
