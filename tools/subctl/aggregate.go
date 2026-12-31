package main

import (
	"fmt"
	"net"
	"net/url"
	"regexp"
	"sort"
	"strings"

	"gopkg.in/yaml.v3"
)

func keys[T any](m map[string]T) []string {
	var a []string
	for k := range m {
		a = append(a, k)
	}
	sort.Strings(a)
	return a
}
func (db *DB) primary() {
	if _, ok := db.Items[db.Active]; !ok {
		db.Active = ""
		if len(db.Items) > 0 {
			db.Active = keys(db.Items)[0]
		}
	}
}

var hostname = regexp.MustCompile(`^[a-z0-9_][a-z0-9._-]*$`)
var regions = []string{"香港", "台湾", "日本", "美国", "新加坡", "其他地区"}
var patterns = []string{
	`香港|港岛|港島|🇭🇰|hong[ -]?kong|(?:^|[^a-z])(?:hk|hkg)(?:[^a-z]|$)`,
	`台湾|台灣|臺灣|台北|臺北|🇹🇼|taiwan|taipei|(?:^|[^a-z])(?:tw|twn|tpe)(?:[^a-z]|$)`,
	`日本|东京|東京|大阪|🇯🇵|japan|tokyo|osaka|(?:^|[^a-z])(?:jp|jpn|nrt|kix)(?:[^a-z]|$)`,
	`美国|美國|洛杉矶|洛杉磯|纽约|紐約|西雅图|圣何塞|🇺🇸|united states|los angeles|new york|seattle|(?:^|[^a-z])(?:us|usa|lax|sfo|sjc|nyc)(?:[^a-z]|$)`,
	`新加坡|狮城|獅城|🇸🇬|singapore|(?:^|[^a-z])(?:sg|sgp|sin)(?:[^a-z]|$)`,
}
var classifiers = func() []*regexp.Regexp {
	var r []*regexp.Regexp
	for _, s := range patterns {
		r = append(r, regexp.MustCompile("(?i)"+s))
	}
	return r
}()

func indexOf(name string) int {
	for i, r := range regions {
		if r == name {
			return i
		}
	}
	return len(regions) - 1
}
func region(name string) int {
	for i, r := range classifiers {
		if r.MatchString(name) {
			return i
		}
	}
	return len(patterns)
}

// Keep the first matching policy in source order, including wildcard keys.
type policies struct {
	values object
	order  []string
}

func (p *policies) add(k string, v any) {
	if p.values == nil {
		p.values = object{}
	}
	if _, ok := p.values[k]; !ok {
		p.order = append(p.order, k)
		p.values[k] = v
	}
}
func (p policies) MarshalYAML() (any, error) {
	n := yaml.Node{Kind: yaml.MappingNode}
	for _, k := range p.order {
		var v yaml.Node
		if e := v.Encode(p.values[k]); e != nil {
			return nil, e
		}
		n.Content = append(n.Content, &yaml.Node{Kind: yaml.ScalarNode, Tag: "!!str", Value: k}, &v)
	}
	return &n, nil
}
func field(n *yaml.Node, k string) *yaml.Node {
	if n != nil {
		for i := 0; i+1 < len(n.Content); i += 2 {
			if n.Content[i].Value == k {
				return n.Content[i+1]
			}
		}
	}
	return nil
}
func str(v any) string { s, _ := v.(string); return s }
func obj(v any) object {
	if v == nil {
		return object{}
	}
	m, ok := v.(object)
	need(ok, "订阅字段应为映射")
	return m
}
func arr(v any) []any {
	if v == nil {
		return nil
	}
	a, ok := v.([]any)
	need(ok, "订阅字段应为列表")
	return a
}

func aggregate(db DB) string { return aggregateMode(db, "tun") }

func aggregateMode(db DB, mode string) string {
	db.primary()
	if db.Active == "" {
		return ""
	}
	ids := keys(db.Items)
	rank := map[string]int{}
	for i, id := range ids {
		rank[id] = i + 1
	}
	sort.SliceStable(ids, func(i, j int) bool { return ids[i] == db.Active && ids[j] != db.Active })
	var dns object
	hosts, providers, rulesets := object{}, object{}, object{}
	var policiesNormal, policiesProxy policies
	var proxies []any
	members := make([][]string, len(regions))
	seen := map[string]bool{}
	for _, id := range ids {
		p := db.Items[id]
		raw := compose(p, id)
		m := parse(raw)
		d := dnsOf(m)
		remapDNS(d, parse(p.Raw))
		if dns == nil {
			dns = d
		}
		for k, v := range obj(m["hosts"]) {
			if _, ok := hosts[k]; !ok {
				hosts[k] = v
			}
		}
		for k, v := range obj(m["rule-providers"]) {
			if _, ok := rulesets[k]; !ok {
				rulesets[k] = v
			}
		}
		var tree yaml.Node
		need(yaml.Unmarshal([]byte(raw), &tree) == nil, "DNS 解析失败")
		dn := field(tree.Content[0], "dns")
		// Secondary defaults must not override a private primary DNS policy.
		if id != db.Active && originalDNS(p) == nil {
			dn = nil
		}
		for _, key := range []string{"nameserver-policy", "proxy-server-nameserver-policy"} {
			pol := &policiesNormal
			if key == "proxy-server-nameserver-policy" {
				pol = &policiesProxy
			}
			if node := field(dn, key); node != nil {
				entries := obj(d[key])
				for i := 0; i < len(node.Content); i += 2 {
					k := node.Content[i].Value
					pol.add(k, entries[k])
					// Without a dedicated proxy resolver, retain the source’s normal split DNS for node lookups.
					if key == "nameserver-policy" && absent(d["proxy-server-nameserver"]) && d["proxy-server-nameserver-policy"] == nil {
						policiesProxy.add(k, entries[k])
					}
				}
			}
		}
		if id != db.Active && filterMode(dns) == filterMode(d) && filterMode(dns) != "rule" {
			for _, v := range arr(d["fake-ip-filter"]) {
				dns["fake-ip-filter"] = append(arr(dns["fake-ip-filter"]), v)
			}
		}
		servers := d["proxy-server-nameserver"]
		if absent(servers) {
			servers = d["nameserver"]
		}
		names := map[string]string{}
		exclude := exclusions(p.Exclude)
		nodes := exclude.nodes(m["proxies"])
		for _, v := range nodes {
			n := obj(v)
			name := str(n["name"])
			need(name != "", "节点缺少名称")
			full := fmt.Sprintf("[%d·%s] %s", rank[id], p.Name, name)
			need(!seen[full], "同一订阅内节点重名")
			seen[full] = true
			names[name] = full
		}
		for _, v := range nodes {
			n := obj(v)
			name := str(n["name"])
			n["name"] = names[name]
			i := region(name)
			members[i] = append(members[i], names[name])
			proxies = append(proxies, n)
			if ref := str(n["dialer-proxy"]); ref != "" && ref != "DIRECT" {
				need(names[ref] != "", "链式代理引用了无法聚合的代理组")
				n["dialer-proxy"] = names[ref]
			}
			policiesProxy.node(n, servers)
		}
		for j, k := range keys(obj(m["proxy-providers"])) {
			pr := obj(obj(m["proxy-providers"])[k])
			exclude.provider(pr)
			if pr["type"] == "inline" && len(arr(pr["payload"])) == 0 {
				continue
			}
			for _, node := range arr(pr["payload"]) {
				policiesProxy.node(obj(node), servers)
			}
			key := fmt.Sprintf("S%dP%d", rank[id], j+1)
			ov := obj(pr["override"])
			ov["additional-prefix"] = "[" + key + "] " + str(ov["additional-prefix"])
			pr["override"] = ov
			providers[key] = pr
		}
	}
	if len(policiesNormal.order) > 0 {
		dns["nameserver-policy"] = policiesNormal
	}
	if len(policiesProxy.order) > 0 {
		dns["proxy-server-nameserver-policy"] = policiesProxy
		if absent(dns["proxy-server-nameserver"]) {
			dns["proxy-server-nameserver"] = dns["nameserver"]
			if absent(dns["proxy-server-nameserver"]) {
				dns["proxy-server-nameserver"] = dnsOf(defaults())["proxy-server-nameserver"]
			}
		}
	}
	base := routingDefaults(mode)
	for k, v := range obj(base["rule-providers"]) {
		_, exists := rulesets[k]
		need(!exists, "机场规则集名称与模块保留名称冲突: "+k)
		rulesets[k] = v
	}
	var choices []string
	var groups []any
	for i, name := range regions {
		if len(members[i]) == 0 && len(providers) == 0 {
			continue
		}
		choices = append(choices, name)
		g := object{"name": name, "type": "smart", "url": "https://www.gstatic.com/generate_204", "interval": 300, "empty-fallback": "REJECT"}
		if len(members[i]) > 0 {
			g["proxies"] = members[i]
		}
		if len(providers) > 0 {
			g["use"] = keys(providers)
			if i < len(patterns) {
				g["filter"] = "(?i)" + patterns[i]
			}
			if i > 0 {
				g["exclude-filter"] = `(?i)^\[S[0-9]+P[0-9]+\].*(?:` + strings.Join(patterns[:i], "|") + ")"
			}
		}
		groups = append(groups, g)
	}
	if len(providers) > 0 && len(proxies) == 0 {
		choices = append([]string{"全部节点"}, choices...)
		groups = append(groups, object{"name": "全部节点", "type": "smart", "use": keys(providers), "url": "https://www.gstatic.com/generate_204", "interval": 300, "empty-fallback": "REJECT"})
	}
	need(len(choices) > 0, "订阅库没有节点或提供者")
	// Prefer a known nonempty region while dynamic providers are still loading.
	if len(providers) > 0 && len(proxies) > 0 {
		sort.SliceStable(choices, func(i, j int) bool {
			return len(members[indexOf(choices[i])]) > 0 && len(members[indexOf(choices[j])]) == 0
		})
	}
	selector := object{"name": "Proxy", "type": "select", "proxies": append(choices, "DIRECT")}
	out := object{"mode": "rule", "ipv6": true, "profile": object{"store-selected": true}, "dns": dns, "proxies": proxies, "proxy-groups": append([]any{selector}, groups...), "rules": base["rules"]}
	if len(proxies) == 0 {
		delete(out, "proxies")
	}
	if len(providers) > 0 {
		out["proxy-providers"] = providers
	}
	if len(rulesets) > 0 {
		out["rule-providers"] = rulesets
	}
	if len(hosts) > 0 {
		out["hosts"] = hosts
	}
	return encodeProfile(out)
}

func encodeProfile(out object) string {
	b, e := yaml.Marshal(out)
	need(e == nil && len(b) < 16<<20, "聚合配置编码失败或超过 16 MiB")
	return string(b)
}
func (p *policies) node(n object, servers any) {
	host := strings.ToLower(strings.TrimSuffix(str(n["server"]), "."))
	if net.ParseIP(host) == nil && hostname.MatchString(host) && !absent(servers) {
		p.add(host, servers)
	}
}

func absent(v any) bool { a, ok := v.([]any); return v == nil || ok && len(a) == 0 || v == "" }
func filterMode(d object) string {
	if s := str(d["fake-ip-filter-mode"]); s != "" {
		return s
	}
	return "blacklist"
}

// DNS selectors that referred to removed subscription groups follow the aggregate selector.
// Unknown fragments (network interfaces and transport parameters) are preserved.
func remapDNS(d object, source object) {
	names := map[string]bool{}
	for _, v := range arr(source["proxy-groups"]) {
		names[str(obj(v)["name"])] = true
	}
	for _, v := range arr(source["proxies"]) {
		names[str(obj(v)["name"])] = true
	}
	var walk func(any) any
	walk = func(v any) any {
		switch x := v.(type) {
		case string:
			parts := strings.SplitN(x, "#", 2)
			if len(parts) == 2 {
				decoded, err := url.PathUnescape(parts[1])
				if err != nil {
					return x
				}
				params := strings.Split(decoded, "&")
				for i, p := range params {
					if p != "DIRECT" && p != "REJECT" && names[p] {
						params[i] = "Proxy"
					}
				}
				return parts[0] + "#" + strings.Join(params, "&")
			}
			return x
		case []any:
			for i, e := range x {
				x[i] = walk(e)
			}
			return x
		case object:
			for k, e := range x {
				x[k] = walk(e)
			}
			return x
		}
		return v
	}
	walk(d)
}
