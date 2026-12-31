package main

import (
	"reflect"
	"strings"
	"testing"

	"gopkg.in/yaml.v3"
)

// Frozen v0.9 bytes, including comments and the final newline.
const stockV09 = `# Concord Root · 只编辑此配置；端口、控制器和 tun 由模块生成。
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
    'geosite:cn': [https://dns.alidns.com/dns-query, https://doh.pub/dns-query]

# 通过 WebUI 添加订阅。手动维护时请同步修改 Proxy 成员。
proxies: []
proxy-groups:
  - name: Proxy
    type: select
    proxies: [DIRECT]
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

func TestTemplateMigration(t *testing.T) {
	if !reflect.DeepEqual(parse(strings.ReplaceAll(stockV09, "ipv6: true", "ipv6: false")), defaults()) {
		t.Fatal("guide changed the default routing or DNS policy")
	}
	for name, profile := range map[string]string{
		"stock":   stockV09,
		"comment": stockV09 + "# 我的备注\n",
		"edited":  strings.Replace(stockV09, "mode: rule", "mode: global", 1),
		"crlf":    strings.ReplaceAll(stockV09, "\n", "\r\n"),
		"trimmed": strings.TrimSuffix(stockV09, "\n"),
	} {
		t.Run(name, func(t *testing.T) {
			root := t.TempDir()
			s := rootState{
				Schema: 1, Mode: "tproxy", Secret: strings.Repeat("a", 48),
				Apps:    appSettings{Policy: "allow", Packages: []string{"org.test"}},
				Profile: profile, Subscriptions: DB{Items: map[string]Profile{}},
			}
			s.CN.Flags, s.CN.Slot = "10", "a"
			raw, err := yaml.Marshal(s)
			if err != nil {
				t.Fatal(err)
			}
			legacy := "# 旧版设置\n" + string(raw)
			statePut(t, root, profileFile, legacy)
			stateOK(t, "state-init", root)
			if name == "stock" {
				s.Profile = defaultsYAML
			}
			got, err := readState(root)
			if err != nil || !reflect.DeepEqual(got.rootState, s) || stateGet(t, root, backupFile) != legacy {
				t.Fatal("migration changed profile, settings or backup unexpectedly", err)
			}
		})
	}
}

func TestTemplateSettingsComments(t *testing.T) {
	root, run := t.TempDir(), t.TempDir()
	stateOK(t, "state-init", root)
	manual := strings.Replace(stateGet(t, root, settingsFile), "mode: tun", "mode: tun # 我的备注", 1)
	statePut(t, root, settingsFile, manual)
	stateOK(t, "state-export", root, run)
	statePut(t, run, "mode", "mixed\n")
	stateOK(t, "state-save", root, run)
	stateOK(t, "state-init", root)
	got := stateGet(t, root, settingsFile)
	if !strings.Contains(got, "mode: mixed # 我的备注") || !strings.Contains(got, "apps.packages") || !strings.Contains(got, "控制器密钥") {
		t.Fatal("settings update lost guide or user comment")
	}
}
