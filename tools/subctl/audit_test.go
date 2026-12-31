package main

import (
	"strings"
	"testing"
)

func TestAuditedDefaults(t *testing.T) {
	d := dnsOf(defaults())
	for _, k := range []string{"default-nameserver", "nameserver", "direct-nameserver", "proxy-server-nameserver"} {
		for _, x := range arr(d[k]) {
			if !strings.HasPrefix(str(x), "https://") {
				t.Fatal(k, x)
			}
		}
	}
	p := Profile{Options: Options{Name: "Only JP"}, Raw: `proxy-providers:
  japan: {type: http, url: https://example.invalid/nodes}
proxy-groups:
 - {name: 旧代理, type: select, proxies: [DIRECT]}
dns:
 nameserver: ["https://1.1.1.1/dns-query#%E6%97%A7%E4%BB%A3%E7%90%86&h3=true"]
 direct-nameserver: ["https://223.5.5.5/dns-query#wlan0"]
rules: [MATCH]`}
	o := parse(aggregate(DB{Items: map[string]Profile{"1": p}}))
	groups := arr(o["proxy-groups"])
	if arr(obj(groups[0])["proxies"])[0] != "全部节点" {
		t.Fatal(groups[0])
	}
	d = dnsOf(o)
	if arr(d["nameserver"])[0] != "https://1.1.1.1/dns-query#Proxy&h3=true" || !strings.HasSuffix(str(arr(d["direct-nameserver"])[0]), "#wlan0") {
		t.Fatal(d)
	}
}
