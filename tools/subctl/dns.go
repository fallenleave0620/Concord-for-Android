package main

import (
	"net/netip"
	"net/url"
	"slices"
	"strings"

	"gopkg.in/yaml.v3"
)

// Inspect the effective values (including aliases and merge keys), but never
// marshal this map back over the original ordered DNS policies.
func checkDNS(top *yaml.Node, overrides object) error {
	var cfg struct{ DNS object }
	if top.Decode(&cfg) != nil {
		return badState
	}
	d := cfg.DNS
	for _, key := range []string{"nameserver", "default-nameserver", "direct-nameserver", "proxy-server-nameserver", "fallback", "nameserver-policy", "proxy-server-nameserver-policy"} {
		if loopsDNS(d[key]) {
			return badState
		}
	}
	// A disabled or missing DNS section may have no upstream at all. Prefer
	// existing resolvers; the factory bootstrap uses IPs and needs no Proxy group.
	if absent(d["nameserver"]) {
		for _, k := range []string{"direct-nameserver", "proxy-server-nameserver", "default-nameserver", "fallback"} {
			if !absent(d[k]) {
				overrides["nameserver"] = d[k]
				return nil
			}
		}
		overrides["nameserver"] = dnsOf(defaults())["default-nameserver"]
	}
	return nil
}

// Normal DNS may explicitly route through the aggregate proxy; using it
// unchanged for a node lookup could require that very node to be online.
func bootstrapServers(value any) any {
	servers, list := value.([]any)
	if !list {
		servers = []any{value}
	}
	var direct []any
	for _, server := range servers {
		_, fragment, _ := strings.Cut(str(server), "#")
		params := strings.Split(fragment, "&")
		if !absent(server) && !slices.Contains(params, "Proxy") && !slices.Contains(params, "RULES") {
			direct = append(direct, server)
		}
	}
	if len(direct) == 0 {
		return nil
	}
	if !list {
		return value
	}
	return direct
}

func nodeResolvers(d object) any {
	if v := d["proxy-server-nameserver"]; !absent(v) {
		return v
	}
	for _, key := range []string{"nameserver", "direct-nameserver", "default-nameserver", "fallback"} {
		if direct := bootstrapServers(d[key]); direct != nil {
			return direct
		}
	}
	return dnsOf(defaults())["default-nameserver"]
}

func loopsDNS(v any) bool {
	switch x := v.(type) {
	case string:
		s, _, _ := strings.Cut(strings.TrimSpace(x), "#")
		if !strings.Contains(s, "://") {
			s = "udp://" + s
		}
		u, err := url.Parse(s)
		if err != nil || strings.TrimLeft(u.Port(), "0") != "1053" {
			return false
		}
		host := strings.TrimSuffix(u.Hostname(), ".")
		ip, _ := netip.ParseAddr(host)
		return strings.EqualFold(host, "localhost") || ip.IsLoopback() || ip.IsUnspecified()
	case []any:
		for _, item := range x {
			if loopsDNS(item) {
				return true
			}
		}
	case object:
		for _, item := range x {
			if loopsDNS(item) {
				return true
			}
		}
	}
	return false
}
