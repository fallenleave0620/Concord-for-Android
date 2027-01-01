package main

import (
	"bytes"
	"fmt"
	"io"
	"net"
	"net/url"
	"os"
	"strconv"
	"strings"

	"gopkg.in/yaml.v3"
)

// Project the startup document, not the current settings. Rebuild nodes to keep
// mapping/list order without passing comments, tags or anchors to the bridge.
type preview struct {
	nodes, providers, hosts map[string]string
}

const hiddenValue = "<redacted>"

func (p *preview) index(n *yaml.Node) {
	if n == nil {
		return
	}
	if n.Kind == yaml.SequenceNode {
		for _, item := range n.Content {
			p.index(item)
		}
		return
	}
	if n.Kind != yaml.MappingNode {
		return
	}
	for i := 0; i < len(n.Content); i += 2 {
		k, v := n.Content[i].Value, n.Content[i+1]
		switch k {
		case "payload":
			p.index(v)
		case "name":
			if v.Value != "" {
				p.nodes[v.Value] = fmt.Sprintf("Node-%d", len(p.nodes)+1)
			}
		case "server":
			if v.Value != "" {
				p.hosts[normalizedHost(v.Value)] = fmt.Sprintf("node-%d.invalid", len(p.hosts)+1)
			}
		}
	}
}

func normalizedHost(s string) string { return strings.ToLower(strings.TrimSuffix(s, ".")) }

func (p *preview) resolver(s string) string {
	base, fragment, _ := strings.Cut(s, "#")
	base, _, _ = strings.Cut(base, "?")
	if strings.Contains(base, "://") {
		u, e := url.Parse(base)
		if e != nil || u.User != nil {
			return hiddenValue
		}
		switch u.Scheme {
		case "https", "http", "h3", "tls", "quic", "udp", "tcp":
			if u.Path != "" && u.Path != "/" && u.Path != "/dns-query" {
				return hiddenValue
			}
			host := u.Hostname()
			if net.ParseIP(host) == nil && (!strings.Contains(host, ".") || !hostname.MatchString(host)) {
				return hiddenValue
			}
			if p.hosts[normalizedHost(host)] != "" {
				return hiddenValue
			}
			base = u.Scheme + "://" + u.Host + u.Path
		case "system", "dhcp":
			if strings.ContainsAny(base, "@%") || u.Path != "" {
				return hiddenValue
			}
		default:
			return hiddenValue
		}
	} else if net.ParseIP(base) == nil && base != "system" && !strings.HasPrefix(base, "rcode:") {
		host, port, e := net.SplitHostPort(base)
		_, portErr := strconv.ParseUint(port, 10, 16)
		if e != nil || portErr != nil || net.ParseIP(host) == nil || p.hosts[normalizedHost(host)] != "" {
			return hiddenValue
		}
	}
	if p.hosts[normalizedHost(base)] != "" || (strings.HasPrefix(base, "rcode:") && !inFields(base, "rcode:success rcode:format_error rcode:server_failure rcode:name_error rcode:not_implemented rcode:refused")) {
		return hiddenValue
	}
	var opts []string
	for _, opt := range strings.Split(fragment, "&") {
		if alias, ok := p.nodes[opt]; ok {
			opts = append(opts, alias)
			continue
		}
		switch opt {
		case "Proxy", "DIRECT", "RULES", "h3=true", "h3=false", "skip-cert-verify=true", "disable-ipv6=true":
			opts = append(opts, opt)
		}
	}
	if len(opts) > 0 {
		base += "#" + strings.Join(opts, "&")
	}
	return base
}

func (p *preview) rule(s string) string {
	parts := strings.Split(s, ",")
	if len(parts) < 2 || strings.Contains(s, "://") {
		return hiddenValue
	}
	for i, part := range parts {
		v := strings.TrimSpace(part)
		if i == 1 && len(parts) > 2 && strings.HasPrefix(parts[0], "DOMAIN") && !strings.Contains(v, ".") && !hostname.MatchString(v) {
			parts[i] = "domain.invalid"
			continue
		}
		if alias, ok := p.nodes[v]; ok {
			parts[i] = alias
		} else if h := p.hosts[normalizedHost(v)]; h != "" {
			parts[i] = h
		}
	}
	return strings.Join(parts, ",")
}

func inFields(key, fields string) bool {
	return key != "" && !strings.ContainsAny(key, " \t\n") && strings.Contains(" "+fields+" ", " "+key+" ")
}

// Only known structures may contain nested data. In particular, do not
// descend into arbitrary headers, plugin options or authentication records.
const previewMaps = "tun dns tun-inbound profile hosts sniffer sniff HTTP TLS QUIC fallback-filter nameserver-policy proxy-server-nameserver-policy proxies proxy-groups proxy-providers rule-providers listeners health-check override payload ws-opts grpc-opts reality-opts smux h2-opts http-opts plugin-opts ech-opts geox-url external-controller-cors sub-rules ntp experimental tls"
const previewLists = "rules authentication users dns-hijack fake-ip-filter domain ipcidr geosite geoip-code nameserver default-nameserver proxy-server-nameserver direct-nameserver fallback use alpn ports include-interface exclude-interface include-uid exclude-uid include-package exclude-package route-address route-exclude-address route-address-set route-exclude-address-set inet4-address inet6-address skip-domain force-domain skip-src-address skip-dst-address lan-allowed-ips lan-disallowed-ips skip-auth-prefixes allow-origins tunnels"
const previewStrings = "cache-algorithm packet-encoding udp-over-tcp-version obfs plugin network-mode mode log-level bind-address external-controller external-controller-tls device stack enhanced-mode fake-ip-range fake-ip-filter-mode listen type network cipher security flow udp-over-tcp-version client-fingerprint fingerprint ip-version strategy behavior format method interface-name interface find-process-mode global-client-fingerprint geodata-loader geosite-matcher memory-limit memory-safety-margin empty-fallback filter exclude-filter exclude-type routing-mark port ports expected-status dns-hijack domain ipcidr geosite geoip-code alpn include-interface exclude-interface include-uid exclude-uid include-package exclude-package route-address route-exclude-address route-address-set route-exclude-address-set inet4-address inet6-address skip-domain force-domain skip-src-address skip-dst-address lan-allowed-ips lan-disallowed-ips skip-auth-prefixes allow-origins"

func (p *preview) scalar(n *yaml.Node, section, key string) *yaml.Node {
	s := n.Value
	value := hiddenValue
	switch {
	case key == "rules" || section == "sub-rules":
		value = p.rule(s)
	case section == "nameserver-policy" || section == "proxy-server-nameserver-policy" || inFields(key, "nameserver default-nameserver proxy-server-nameserver direct-nameserver fallback"):
		value = p.resolver(s)
	case section == "hosts":
		if h := p.hosts[normalizedHost(s)]; h != "" {
			value = h
		} else if net.ParseIP(s) != nil || hostname.MatchString(s) {
			value = s
		}
	case key == "server" && p.hosts[normalizedHost(s)] != "":
		value = p.hosts[normalizedHost(s)]
	case key == "use":
		value = p.providers[s]
		if value == "" {
			value = hiddenValue
		}
	case inFields(key, "name proxies dialer-proxy proxy detour outbound"):
		if alias, ok := p.nodes[s]; ok {
			value = alias
		} else if !strings.Contains(s, "://") {
			value = s
		}
	case key == "external-ui" && s == "ui-official":
		value = s
	case key == "allow-origins" && s == "http://127.0.0.1:9090":
		value = s
	case key == "port" && n.ShortTag() == "!!str":
		if port, e := strconv.ParseUint(s, 10, 16); e == nil {
			return &yaml.Node{Kind: yaml.ScalarNode, Tag: "!!int", Value: strconv.Itoa(int(port))}
		}
	case key == "url" && s == "https://www.gstatic.com/generate_204":
		value = s
	case inFields(key, "fake-ip-filter") && !strings.Contains(s, "://"):
		value = s
	case inFields(key, previewStrings) && !strings.Contains(s, "://") && !strings.Contains(s, "@"):
		value = s
	case inFields(n.ShortTag(), "!!bool !!int !!float !!null") && inFields(key, "enable ipv6 allow-lan mixed-port port socks-port redir-port tproxy-port mtu auto-route auto-detect-interface strict-route auto-redirect disable-icmp-forwarding endpoint-independent-nat udp-timeout gso gso-max-size respect-rules use-hosts use-system-hosts prefer-h3 direct-nameserver-follow-policy cache-size geoip store-selected store-fake-ip tcp-concurrent unified-delay keep-alive-interval keep-alive-idle disable-keep-alive routing-mark geodata-mode geo-auto-update geo-update-interval memory-watchdog memory-limit memory-safety-margin memory-report-only interval tolerance timeout lazy udp tls tfo mptcp skip-cert-verify disable-udp include-all include-all-proxies include-all-providers max-failed-times hidden xudp packet-addr alterId up down up-speed down-speed max-early-data max-connections min-streams max-streams padding force-dns-mapping parse-pure-ip override-destination sniffing enable-process allow-private-network"):
		value = s
	}
	if value == s && inFields(n.ShortTag(), "!!bool !!int !!float !!null") {
		return &yaml.Node{Kind: yaml.ScalarNode, Tag: n.ShortTag(), Value: s}
	}
	return &yaml.Node{Kind: yaml.ScalarNode, Tag: "!!str", Value: value}
}

func (p *preview) project(n *yaml.Node, section, key string, depth int) (*yaml.Node, error) {
	if depth > 64 || n.Kind == yaml.AliasNode || n.Anchor != "" {
		return nil, badState
	}
	if n.Kind == yaml.ScalarNode {
		return p.scalar(n, section, key), nil
	}
	out := &yaml.Node{Kind: n.Kind}
	if n.Kind == yaml.SequenceNode {
		for _, v := range n.Content {
			item, e := p.project(v, section, key, depth+1)
			if e != nil {
				return nil, e
			}
			out.Content = append(out.Content, item)
		}
		return out, nil
	}
	if n.Kind != yaml.MappingNode {
		return nil, badState
	}
	seen := map[string]bool{}
	for i := 0; i < len(n.Content); i += 2 {
		k, v := n.Content[i], n.Content[i+1]
		if k.Kind != yaml.ScalarNode || k.ShortTag() != "!!str" {
			return nil, badState
		}
		name := k.Value
		childKey := name
		switch key {
		case "proxy-providers":
			name = p.providers[name]
			childKey = "provider"
		case "rule-providers":
			childKey = "provider"
		case "hosts", "nameserver-policy", "proxy-server-nameserver-policy":
			if h := p.hosts[normalizedHost(name)]; h != "" {
				name = h
			}
			childKey = "entry"
		case "sub-rules":
			childKey = "rules"
		default:
			if name == "secret" {
				continue
			}
			if inFields(name, "users authentication") {
				v = &yaml.Node{Kind: yaml.ScalarNode, Tag: "!!str", Value: hiddenValue}
			}
			if !inFields(name, previewMaps+" "+previewLists+" "+previewStrings) && v.Kind != yaml.ScalarNode {
				v = &yaml.Node{Kind: yaml.ScalarNode, Tag: "!!str", Value: hiddenValue}
			}
		}
		if seen[name] || strings.Contains(name, "://") {
			return nil, badState
		}
		seen[name] = true
		child, e := p.project(v, key, childKey, depth+1)
		if e != nil {
			return nil, e
		}
		out.Content = append(out.Content, &yaml.Node{Kind: yaml.ScalarNode, Tag: "!!str", Value: name}, child)
	}
	return out, nil
}

func runtimeView(data []byte) (string, error) {
	var doc yaml.Node
	dec := yaml.NewDecoder(bytes.NewReader(data))
	if dec.Decode(&doc) != nil || dec.Decode(new(yaml.Node)) != io.EOF || len(doc.Content) != 1 {
		return "", badState
	}
	root := doc.Content[0]
	if root.Kind != yaml.MappingNode || field(root, "mixed-port") == nil {
		return "", badState
	}
	p := preview{map[string]string{}, map[string]string{}, map[string]string{}}
	p.index(field(root, "proxies"))
	if providers := field(root, "proxy-providers"); providers != nil {
		if providers.Kind != yaml.MappingNode {
			return "", badState
		}
		for i := 0; i < len(providers.Content); i += 2 {
			p.providers[providers.Content[i].Value] = fmt.Sprintf("Provider-%d", i/2+1)
			p.index(field(providers.Content[i+1], "payload"))
		}
	}
	out, e := p.project(root, "", "", 0)
	if e != nil {
		return "", badState
	}
	var buf bytes.Buffer
	enc := yaml.NewEncoder(&buf)
	enc.SetIndent(2)
	if enc.Encode(out) != nil || enc.Close() != nil {
		return "", badState
	}
	return buf.String(), nil
}

func showRuntime() {
	const file = "candidate.yaml"
	const maxSize = 17 << 20
	info, err := os.Lstat(file)
	need(err == nil && info.Mode().IsRegular() && info.Size() > 0 && info.Size() <= maxSize, "运行配置不可用")
	data, err := os.ReadFile(file)
	need(err == nil && int64(len(data)) == info.Size(), "运行配置读取失败")
	text, err := runtimeView(data)
	need(err == nil, "运行配置无法解析")
	fmt.Print(text)
}
