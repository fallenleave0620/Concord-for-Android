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
const defaultsYAML = `# Concord for Android · 本地分流（仅在没有订阅时使用）
# 有订阅时，请在 WebUI 管理订阅和 DNS 覆写。手改此文件后需重启服务。
# 接管模式和应用名单在 settings.yaml；端口、控制器、密钥和 tun 由模块生成，请勿在此添加。
# 使用空格缩进。配置可能包含节点密码，请勿公开分享。

# rule 按下方 rules 分流，与 settings.yaml 中的接管模式不同。
mode: rule
log-level: warning
ipv6: false
profile:
  store-selected: true

# DNS：默认用国内 DNS 解析节点和直连域名，其他查询经 Proxy 组发送。
# 若重命名 Proxy，请同步修改下方的 #Proxy 和 rules 中的组名。
dns:
  enable: true
  listen: 127.0.0.1:1053
  ipv6: false
  enhanced-mode: redir-host
  default-nameserver: [https://223.5.5.5/dns-query, https://223.6.6.6/dns-query]
  proxy-server-nameserver: [https://dns.alidns.com/dns-query, https://doh.pub/dns-query]
  direct-nameserver: [https://dns.alidns.com/dns-query, https://doh.pub/dns-query]
  nameserver: ["https://1.1.1.1/dns-query#Proxy", "https://8.8.8.8/dns-query#Proxy"]
  nameserver-policy:
    '+.cn': [https://dns.alidns.com/dns-query, https://doh.pub/dns-query]
    'geosite:cn': [https://dns.alidns.com/dns-query, https://doh.pub/dns-query]

# 节点与策略组：初始只有 DIRECT（直连），不会自动获得代理节点。
# 手动添加节点时，将 proxies: [] 改为节点列表，并把节点名加入下方 Proxy 组。
proxies: []
proxy-groups:
  - name: Proxy
    type: select
    proxies: [DIRECT]

# 分流规则从上往下匹配，命中即停止。自定义规则放在需要优先匹配的位置。
# 默认局域网和国内流量直连，其余交给 Proxy；最后一条 MATCH 用于兜底。
# TProxy 只对完全未改动的出厂模板自动替换国内 IP 规则，修改注释也会停用此替换。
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
  - GEOSITE,cn,DIRECT
  - GEOSITE,geolocation-!cn,Proxy
  - GEOIP,CN,DIRECT,no-resolve
  - MATCH,Proxy
`

func defaults() object { return parse(defaultsYAML) }

// Only TProxy shares its kernel bypass lists with the core IP rules.
func routingDefaults(mode string) object {
	base := defaults()
	if mode != "tproxy" {
		return base
	}
	rules := arr(base["rules"])
	providers := object{}
	var result []any
	for _, rule := range rules {
		if str(rule) != "GEOIP,CN,DIRECT,no-resolve" {
			result = append(result, rule)
			continue
		}
		for _, name := range []string{"cc-v4", "cc-v6"} {
			providers[name] = object{"type": "file", "behavior": "ipcidr", "format": "text", "path": "./providers/" + name + ".txt"}
			result = append(result, "RULE-SET,"+name+",DIRECT,no-resolve")
		}
	}
	base["rules"], base["rule-providers"] = result, providers
	return base
}
