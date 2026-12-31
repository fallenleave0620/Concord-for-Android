package main

import (
	"bytes"
	"fmt"
	"io"
	"net"
	"os"
	"strconv"
	"strings"

	"gopkg.in/yaml.v3"
)

// Only project typed fields. Never forward untrusted YAML, comments, unknown
// fields, URLs, provider names or parser errors across the WebUI bridge.
func publicFields(src object, keys string) object {
	dst := object{}
	for _, k := range strings.Fields(keys) {
		switch v := src[k].(type) {
		case bool:
			dst[k] = v
		case int:
			dst[k] = v
		case string:
			if n, e := strconv.Atoi(v); e == nil {
				dst[k] = n
				continue
			}
			if host, port, e := net.SplitHostPort(v); e == nil && net.ParseIP(host) != nil {
				if p, e := strconv.ParseUint(port, 10, 16); e == nil {
					dst[k] = net.JoinHostPort(host, strconv.Itoa(int(p)))
				}
				continue
			}
			switch v {
			case "rule", "global", "direct", "fake-ip", "redir-host", "normal", "ccord0", "tproxy", "redir", "mixed", "debug", "info", "warning", "error", "silent", "gvisor", "system", "auto", "127.0.0.1", "0.0.0.0", "::1":
				dst[k] = v
			}
		}
	}
	return dst
}

func runtimeView(data []byte) (string, error) {
	var src object
	dec := yaml.NewDecoder(bytes.NewReader(data))
	if dec.Decode(&src) != nil || dec.Decode(new(yaml.Node)) != io.EOF || src["mixed-port"] == nil {
		return "", badState
	}
	out := publicFields(src, "mode ipv6 log-level mixed-port redir-port bind-address allow-lan external-controller memory-watchdog memory-limit memory-safety-margin memory-report-only")
	if tun, ok := src["tun"].(object); ok {
		out["tun"] = publicFields(tun, "enable device mtu stack auto-route auto-detect-interface")
	}
	if dns, ok := src["dns"].(object); ok {
		summary := publicFields(dns, "enable listen ipv6 enhanced-mode respect-rules")
		for _, k := range []string{"nameserver", "proxy-server-nameserver", "fallback", "default-nameserver", "direct-nameserver"} {
			if list, ok := dns[k].([]any); ok {
				summary[k+"-count"] = len(list)
			}
		}
		out["dns"] = summary
	}
	if listeners, ok := src["listeners"].([]any); ok {
		var ports []object
		for _, item := range listeners {
			if l, ok := item.(object); ok && len(ports) < 8 {
				ports = append(ports, publicFields(l, "type listen port udp"))
			}
		}
		out["listeners"] = ports
	}
	proxies, _ := src["proxies"].([]any)
	providers, _ := src["proxy-providers"].(object)
	groups, _ := src["proxy-groups"].([]any)
	rules, _ := src["rules"].([]any)
	out["static-proxy-count"] = len(proxies)
	out["provider-count"] = len(providers)
	out["group-count"] = len(groups)
	out["rule-count"] = len(rules)
	types := map[string]int{}
	for _, rule := range rules {
		if s, ok := rule.(string); ok {
			kind, _, _ := strings.Cut(s, ",")
			switch kind {
			case "RULE-SET", "GEOSITE", "GEOIP", "MATCH", "DOMAIN", "DOMAIN-SUFFIX", "IP-CIDR", "IP-CIDR6":
				types[kind]++
			}
		}
	}
	out["rule-types"] = types
	smart := 0
	for _, item := range groups {
		if g, ok := item.(object); ok && g["type"] == "smart" {
			smart++
			if smart == 1 {
				out["first-smart-group"] = publicFields(g, "interval tolerance lazy")
			}
		}
	}
	out["smart-group-count"] = smart
	b, err := yaml.Marshal(out)
	return string(b), err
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
