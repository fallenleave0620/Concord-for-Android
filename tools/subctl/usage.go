package main

import (
	"bytes"
	"math"
	"net/url"
	"regexp"
	"strconv"
	"strings"
)

type usage struct {
	Used   *int64 `json:"used,omitempty" yaml:",omitempty"`
	Total  *int64 `json:"total,omitempty" yaml:",omitempty"`
	Expire *int64 `json:"expire,omitempty" yaml:",omitempty"`
}

func parseUsage(value string) *usage {
	values := map[string]*int64{}
	for _, pair := range strings.Split(value, ";") {
		k, v, ok := strings.Cut(pair, "=")
		if !ok {
			continue
		}
		n, err := strconv.ParseUint(strings.TrimSpace(v), 10, 63)
		if err == nil {
			x := int64(n)
			values[strings.ToLower(strings.TrimSpace(k))] = &x
		}
	}
	u := &usage{}
	up, down := values["upload"], values["download"]
	if up != nil && down != nil && *up <= math.MaxInt64-*down {
		used := *up + *down
		u.Used = &used
	}
	if n := values["total"]; n != nil && *n > 0 {
		u.Total = n
	}
	if n := values["expire"]; n != nil && *n > 0 && *n <= 253402300799 { // through year 9999
		u.Expire = n
	}
	if *u == (usage{}) {
		return nil
	}
	return u
}

const headerLimit = 256 << 10

// curl -D - emits CONNECT, interim and redirect headers before the final
// response. Store only the last block’s numeric counters, never raw headers.
func response(data []byte) ([]byte, *usage) {
	remaining := headerLimit
	for {
		var info string
		var code int
		for first := true; ; first = false {
			line, rest, ok := bytes.Cut(data, []byte("\n"))
			remaining -= len(line) + 1
			if !ok || remaining < 0 {
				return nil, nil
			}
			data = rest
			line = bytes.TrimSuffix(line, []byte("\r"))
			if first {
				parts := strings.Fields(string(line))
				if len(parts) < 2 || !strings.HasPrefix(parts[0], "HTTP/") {
					return nil, nil
				}
				code, _ = strconv.Atoi(parts[1])
			} else if len(line) == 0 {
				break
			} else if k, v, ok := strings.Cut(string(line), ":"); ok && strings.EqualFold(k, "Subscription-Userinfo") {
				info = v
			}
		}
		if !bytes.HasPrefix(data, []byte("HTTP/")) {
			if code < 200 || code >= 300 {
				return nil, nil
			}
			return data, parseUsage(info)
		}
	}
}

func validAgent(s string) bool {
	return len(s) <= 256 && !strings.ContainsFunc(s, func(r rune) bool { return r < 32 || r > 126 })
}

type nodeFilter struct {
	pattern *regexp.Regexp
}

func exclusions(s string) nodeFilter {
	need(len(s) <= 1024, "排除关键词过长（最多 1024 字节）")
	var terms []string
	for _, word := range strings.FieldsFunc(s, func(r rune) bool { return strings.ContainsRune(",，\r\n", r) }) {
		if word = strings.TrimSpace(word); word != "" {
			// Backticks separate provider expressions; encode them as literals.
			terms = append(terms, strings.ReplaceAll(regexp.QuoteMeta(word), "`", `\x60`))
		}
	}
	if len(terms) == 0 {
		return nodeFilter{}
	}
	return nodeFilter{regexp.MustCompile("(?i)(?:" + strings.Join(terms, "|") + ")")}
}

func (e nodeFilter) keep(nodes []any) []any {
	if e.pattern == nil {
		return nodes
	}
	kept := nodes[:0]
	for _, node := range nodes {
		if !e.pattern.MatchString(str(obj(node)["name"])) {
			kept = append(kept, node)
		}
	}
	return kept
}

func (e nodeFilter) nodes(raw any) []any { return e.keep(cleanNodes(raw)) }

func (e nodeFilter) provider(pr object) {
	filterProvider(pr)
	if e.pattern != nil {
		pr["exclude-filter"] = str(pr["exclude-filter"]) + "`" + e.pattern.String()
		if pr["payload"] != nil {
			pr["payload"] = e.keep(arr(pr["payload"]))
		}
	}
}

func listItem(p Profile) object {
	o := p.Options
	u, err := url.Parse(o.URL)
	need(err == nil, "订阅地址无效")
	o.URL = ""
	src := parse(p.Raw)
	dns := dnsOf(src)
	isFake := fakeMode(p, dns)
	e := exclusions(o.Exclude)
	count := len(e.nodes(src["proxies"]))
	for _, raw := range obj(src["proxy-providers"]) {
		pr := obj(raw)
		if pr["type"] == "inline" {
			count += len(e.nodes(pr["payload"]))
		}
	}
	item := object{"settings": o, "host": u.Hostname(), "updated": p.Updated, "fake": isFake, "fallback": dns == nil, "count": count}
	if p.Usage != nil {
		item["usage"] = p.Usage
	}
	return item
}
