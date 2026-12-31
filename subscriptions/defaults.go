package main

import (
	"regexp"
)

const noticePattern = `(?i)(剩余|到期|到期 间|官网|ExpireAt|流量|重置|订阅|Traffic|Expire|Website)`

var notice = regexp.MustCompile(noticePattern)

func cleanNodes(raw any) []any {
	var nodes []any
	for _, v := range arr(raw) {
		if !notice.MatchString(str(obj(v)["name"])) {
			nodes = append(nodes, v)
		}
	}
	return nodes
}

// Provider exclusion runs before override.additional-prefix in Concord.
func filterProvider(pr object) {
	pattern := noticePattern
	if existing := str(pr["exclude-filter"]); existing != "" {
		pattern = existing + "`" + pattern // Concord ORs backtick-separated expressions.
	}
	pr["exclude-filter"] = pattern
	if pr["payload"] != nil {
		pr["payload"] = cleanNodes(pr["payload"])
	}
}

// Keep the offline routing policy identical to the shipped module profile.
const defaultsYAML = `# Concord Root · 只编辑此配置；端口、控制器和 tun 由模块生成。
mode: rule
log-level: warning
ipv6: true
profile:
  store-selected: true
dns:
  enable: true
  listen: 127.0.0.1:1053
  ipv6: true
  enhanced-mode: redir-host
  default-nameserver: [https://223.5.5.5/dns-query, https://223.6.6.6/dns-query]
  proxy-server-nameserver: [https://dns.alidns.com/dns-query, https://doh.pub/dns-query]
  direct-nameserver: [https://dns.alidns.com/dns-query, https://doh.pub/dns-query]
  nameserver: ["https://1.1.1.1/dns-query#Proxy", "https://8.8.8.8/dns-query#Proxy"]
  nameserver-policy:
    '+.cn': [https://dns.alidns.com/dns-query, https://doh.pub/dns-query]
    'rule-set:cc-cn': [https://dns.alidns.com/dns-query, https://doh.pub/dns-query]

# 通过 WebUI 添加订阅。手动维护时请同步修改 Proxy 成员。
proxies: []
proxy-groups:
  - name: Proxy
    type: select
    proxies: [DIRECT]
rule-providers:
  cc-cn: {type: file, behavior: domain, format: text, path: ./providers/cc-cn.txt}
  cc-global: {type: file, behavior: domain, format: text, path: ./providers/cc-global.txt}
  cc-v4: {type: file, behavior: ipcidr, format: text, path: ./providers/cc-v4.txt}
  cc-v6: {type: file, behavior: ipcidr, format: text, path: ./providers/cc-v6.txt}
rules:
  - DOMAIN,localhost,DIRECT
  - DOMAIN-SUFFIX,local,DIRECT
  - DOMAIN-SUFFIX,lan,DIRECT
  - DOMAIN-SUFFIX,home.arpa,DIRECT
  - IP-CIDR,0.0.0.0/8,DIRECT,no-resolve
  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve
  - IP-CIDR,100.64.0.0/10,DIRECT,no-resolve
  - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve
  - IP-CIDR,169.254.0.0/16,DIRECT,no-resolve
  - IP-CIDR,172.16.0.0/12,DIRECT,no-resolve
  - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve
  - IP-CIDR,224.0.0.0/4,DIRECT,no-resolve
  - IP-CIDR6,::1/128,DIRECT,no-resolve
  - IP-CIDR6,fc00::/7,DIRECT,no-resolve
  - IP-CIDR6,fe80::/10,DIRECT,no-resolve
  - IP-CIDR6,ff00::/8,DIRECT,no-resolve
  - DOMAIN-SUFFIX,cn,DIRECT
  - RULE-SET,cc-cn,DIRECT
  - RULE-SET,cc-global,Proxy
  - RULE-SET,cc-v4,DIRECT,no-resolve
  - RULE-SET,cc-v6,DIRECT,no-resolve
  - MATCH,Proxy
`

func defaults() object { return parse(defaultsYAML) }
