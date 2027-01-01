package main

import (
	"crypto/sha256"
	"fmt"
	"gopkg.in/yaml.v3"
	"io"
	"strings"
)

type object = map[string]any

func parse(s string) object {
	var obj object
	d := yaml.NewDecoder(strings.NewReader(s))
	need(d.Decode(&obj) == nil && obj != nil && d.Decode(new(any)) == io.EOF, "需要单文档 Clash YAML，不能是 Base64 节点列表")
	return obj
}
func originalDNS(p Profile) object { return dnsOf(parse(p.Raw)) }
func dnsOf(m object) object {
	v, ok := m["dns"]
	if !ok || v == nil {
		return nil
	}
	dns, ok := v.(object)
	need(ok, "DNS 格式无效")
	return dns
}
func fakeMode(p Profile, dns object) bool {
	if p.Override && p.ModuleDNS {
		return dnsOf(defaults())["enhanced-mode"] == "fake-ip"
	}
	if p.Override && p.Mode != "" {
		return p.Mode == "fake-ip"
	}
	return dns["enhanced-mode"] == "fake-ip"
}
func split(s string) []string {
	return strings.FieldsFunc(s, func(r rune) bool { return r == 10 || r == 13 || r == 32 || r == 44 || r == 9 })
}
func apply(d object, o Options) object {
	if d == nil {
		d = dnsOf(defaults())
	} else if d["enable"] != false && absent(d["nameserver"]) {
		base := dnsOf(defaults())
		for _, k := range []string{"nameserver", "default-nameserver", "proxy-server-nameserver"} {
			if absent(d[k]) {
				d[k] = base[k]
			}
		}
	}
	d["listen"] = "127.0.0.1:1053"
	if !o.Override {
		return d
	}
	d["enable"] = true
	if o.Mode != "" {
		need(o.Mode == "redir-host" || o.Mode == "fake-ip", "DNS 模式无效")
		d["enhanced-mode"] = o.Mode
	}
	if o.Respect != "" {
		need(o.Respect == "true" || o.Respect == "false", "DNS 策略无效")
		d["respect-rules"] = o.Respect == "true"
	}
	if o.Range != "" {
		d["fake-ip-range"] = o.Range
	}
	for k, s := range map[string]string{"nameserver": o.Servers, "default-nameserver": o.Defaults, "fallback": o.Fallback, "direct-nameserver": o.Direct} {
		if a := split(s); len(a) > 0 {
			d[k] = a
		}
	}
	if o.DropPolicy {
		delete(d, "nameserver-policy")
	}
	if o.DropProxy {
		delete(d, "proxy-server-nameserver")
		delete(d, "proxy-server-nameserver-policy")
	}
	if o.DropFilter {
		delete(d, "fake-ip-filter")
		delete(d, "fake-ip-filter-mode")
	}
	if o.DropFallback {
		delete(d, "fallback-filter")
	}
	return d
}

// Only import profile data. Control sockets, inbound listeners and scripts belong to the module.
func compose(p Profile, id string) string {
	src := parse(p.Raw)
	out := object{}
	for _, key := range strings.Fields("mode log-level ipv6 hosts sniffer profile proxies proxy-groups proxy-providers rule-providers rules sub-rules unified-delay tcp-concurrent global-client-fingerprint find-process-mode keep-alive-interval keep-alive-idle disable-keep-alive global-ua") {
		if v, ok := src[key]; ok {
			out[key] = v
		}
	}
	need(out["proxies"] != nil || out["proxy-providers"] != nil, "缺少节点或代理提供者")
	need(out["rules"] != nil || out["proxy-groups"] != nil || out["mode"] == "global", "请使用完整 Clash 配置而非仅节点订阅")
	if p.Override && p.ModuleDNS {
		out["dns"] = dnsOf(defaults())
	} else {
		out["dns"] = apply(dnsOf(src), p.Options)
	}
	for _, key := range []string{"proxy-providers", "rule-providers"} {
		if out[key] == nil {
			continue
		}
		providers, ok := out[key].(object)
		need(ok, "提供者格式无效")
		for name, v := range providers {
			pr, ok := v.(object)
			need(ok, "提供者配置无效")
			delete(pr, "path")
			switch pr["type"] {
			case "http":
				link, _ := pr["url"].(string)
				need(strings.HasPrefix(link, "https://"), "仅允许 HTTPS 提供者")
				pr["path"] = fmt.Sprintf("./providers/%x.yaml", sha256.Sum256([]byte(id+"|"+key+"|"+name+"|"+link)))
			case "inline":
				delete(pr, "url")
			default:
				need(false, "仅支持 http 或 inline 提供者")
			}
		}
	}
	guard(out, 0)
	return string(ordered(p.Raw, out))
}
func guard(v any, depth int) {
	need(depth < 64, "配置嵌套过深")
	switch m := v.(type) {
	case object:
		for k, x := range m {
			if strings.EqualFold(k, "private-key") && m["type"] != "wireguard" {
				need(false, "不导入可能引用本地文件的私钥")
			}
			switch strings.ToLower(k) {
			case "certificate", "ca-file", "script", "scripts", "private-key-path", "certificate-path", "ca-path", "client-key", "client-cert", "key-file", "cert-file", "plugin-path", "external-ui", "external-controller", "secret", "listeners", "mitm":
				need(false, "订阅包含受限的脚本、证书或控制字段")
			}
			guard(x, depth+1)
		}
	case []any:
		for _, x := range m {
			guard(x, depth+1)
		}
	case map[any]any:
		need(false, "配置键必须为字符串")
	}
}

// Concord evaluates nameserver-policy in document order. Reorder the sanitized
// tree without copying any input tags, alias references or removed values.
func ordered(raw string, data object) []byte {
	var src, out yaml.Node
	need(yaml.Unmarshal([]byte(raw), &src) == nil && out.Encode(data) == nil, "配置编码失败")
	preserve(&out, src.Content[0])
	b, e := yaml.Marshal(&out)
	need(e == nil && len(b) < 16<<20, "配置过大或格式错误")
	return b
}
func preserve(dst, src *yaml.Node) {
	if src.Kind == yaml.AliasNode {
		src = src.Alias
	}
	if src.Kind != dst.Kind {
		return
	}
	switch dst.Kind {
	case yaml.SequenceNode:
		for i, c := range dst.Content {
			if i < len(src.Content) {
				preserve(c, src.Content[i])
			}
		}
	case yaml.MappingNode:
		indices := map[string]int{}
		for i := 0; i < len(dst.Content); i += 2 {
			indices[dst.Content[i].Value] = i
		}
		var result []*yaml.Node
		for i := 0; i < len(src.Content); i += 2 {
			key := src.Content[i].Value
			j, ok := indices[key]
			if !ok {
				continue
			}
			delete(indices, key)
			preserve(dst.Content[j+1], src.Content[i+1])
			result = append(result, dst.Content[j:j+2]...)
		}
		for i := 0; i < len(dst.Content); i += 2 {
			if _, ok := indices[dst.Content[i].Value]; ok {
				result = append(result, dst.Content[i:i+2]...)
			}
		}
		dst.Content = result
	}
}
