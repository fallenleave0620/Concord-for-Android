package main

import (
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/url"
	"os"
	"os/exec"
	"strings"
	"time"
	"unicode/utf8"
)

type Options struct {
	Name, URL, Mode, Servers, Defaults, Fallback, Direct, Respect, Range string
	UserAgent, Exclude                                                   string `json:",omitempty" yaml:",omitempty"`
	Override, DropPolicy, DropProxy, DropFilter, DropFallback            bool
	ModuleDNS                                                            bool `json:",omitempty" yaml:",omitempty"`
}
type Profile struct {
	Options
	Raw, Updated string
	Usage        *usage `json:",omitempty" yaml:",omitempty"`
}
type DB struct {
	Active string
	Items  map[string]Profile
}

const limit = 4 << 20

func need(ok bool, msg string) {
	if !ok {
		fmt.Fprintln(os.Stderr, msg)
		os.Exit(1)
	}
}
func output(v any) { need(json.NewEncoder(os.Stdout).Encode(v) == nil, "输出失败") }
func load(path string) DB {
	db := DB{Items: map[string]Profile{}}
	b, e := os.ReadFile(path)
	if os.IsNotExist(e) && path == "subs.json" {
		return db
	}
	need(e == nil && json.Unmarshal(b, &db) == nil && db.Items != nil, "订阅库读取失败")
	return db
}
func fetch(link, agent string) (string, *usage) {
	if agent == "" {
		agent = "clash.meta"
	}
	need(validAgent(agent), "User-Agent 须为至多 256 字节的可打印 ASCII 字符")
	u, e := url.Parse(link)
	need(e == nil && u.Scheme == "https" && u.Hostname() != "" && u.User == nil && !strings.ContainsAny(link, "\"\\\r\n\t "), "请填写有效 HTTPS 订阅地址")
	// Keep bearer URLs out of curl argv and diagnostics. Never run downloaded content.
	c := exec.Command("curl", "-q", "-fsSL", "--globoff", "--proto", "=https", "--proto-redir", "=https", "--max-redirs", "3", "--max-time", "25", "--max-filesize", "4194304", "-D", "-", "-A", agent, "-K", "-")
	c.Stdin = strings.NewReader(`url = "` + link + "\"\n")
	r, e := c.StdoutPipe()
	need(e == nil && c.Start() == nil, "需要支持 HTTPS 的 curl")
	b, e := io.ReadAll(io.LimitReader(r, limit+headerLimit+1))
	r.Close()
	err := c.Wait()
	b, usage := response(b)
	need(e == nil && err == nil && len(b) > 0 && len(b) <= limit && utf8.Valid(b), "订阅下载失败，请检查地址、网络、证书及大小（4 MiB）")
	return string(b), usage
}
func main() {
	if len(os.Args) == 2 && os.Args[1] == "dns-mode" {
		fmt.Println(startupDNS())
		return
	}
	if len(os.Args) == 4 && os.Args[1] == "stage-ui" {
		need(stageDashboard(os.Args[2], os.Args[3]) == nil, "面板缓存同步失败")
		return
	}
	if len(os.Args) > 1 && (os.Args[1] == "core-check" || os.Args[1] == "core-fetch") {
		if err := coreCommand(os.Args[1:]); err != nil {
			need(false, err.Error())
		}
		return
	}
	if len(os.Args) == 2 && os.Args[1] == "runtime-config" {
		showRuntime()
		return
	}
	if len(os.Args) == 3 && os.Args[1] == "network-summary" {
		// Read the settings once; the home page does not need a package scan.
		d, err := networkSummary(os.Args[2])
		need(err == nil, "网络设置读取失败")
		fmt.Println(d.ipv6, d.sharedDNS, d.Apps.Policy, len(d.Apps.Packages), d.autostart)
		return
	}
	if len(os.Args) > 1 && (os.Args[1] == "autostart-get" || os.Args[1] == "autostart-set") {
		need(runSwitch(os.Args[1:], "autostart", "autostart") == nil, "开机自启设置读写失败")
		return
	}
	if len(os.Args) > 1 && (os.Args[1] == "ipv6-get" || os.Args[1] == "ipv6-set") {
		need(runIPv6(os.Args[1:]) == nil, "IPv6 配置读写失败")
		return
	}
	if len(os.Args) > 1 && (os.Args[1] == "dns-share-get" || os.Args[1] == "dns-share-set") {
		need(runDNSShare(os.Args[1:]) == nil, "共享 DNS 配置读写失败")
		return
	}
	if stateCommand(os.Args[1:]) {
		return
	}
	need(len(os.Args) >= 2, "缺少操作")
	op := os.Args[1]
	path := "subs.json"
	if op == "render" && len(os.Args) == 3 {
		path = "subs.next"
	}
	db := load(path)
	db.primary()
	if op == "render" {
		mode := os.Getenv("CONCORD_MODE")
		tune, err := loadTuning()
		need(err == nil, "调优参数无效")
		var body string
		if len(db.Items) > 0 {
			body = aggregateMode(db, mode)
		} else {
			profile, err := os.ReadFile("profile.yaml")
			need(err == nil, "无法读取本地配置")
			need(validLocalProfile(profile), "本地配置无效，或包含模块管理的监听、控制或 TUN 字段")
			if mode == "tproxy" && stockProfile(string(profile)) {
				body = encodeProfile(routingDefaults(mode))
			} else {
				body = string(profile)
			}
		}
		if body != "" {
			body, err = tune.apply(body, len(db.Items) > 0)
			need(err == nil, "无法应用调优配置")
			body, err = renderNetwork(body, mode)
			need(err == nil, "无法应用 IPv6 或 DNS 配置，请检查上游是否指向本机 1053 端口")
			fmt.Print(body)
		}
		return
	}
	if op == "list" {
		items := map[string]object{}
		for id, p := range db.Items {
			items[id] = listItem(p)
		}
		output(map[string]any{"fake": db.Active != "" && items[db.Active]["fake"] == true, "active": db.Active, "items": items})
		return
	}
	if op == "update-all" {
		need(len(db.Items) > 0, "没有可更新的订阅")
		// Stage nothing until every source succeeds. The caller validates the combined profile once.
		for _, id := range keys(db.Items) {
			p := db.Items[id]
			p.Raw, p.Usage = fetch(p.URL, p.UserAgent)
			p.Updated = time.Now().UTC().Format(time.RFC3339)
			db.Items[id] = p
		}
		stageSubscriptions(db)
		return
	}
	need(len(os.Args) == 3, "缺少参数")
	raw, e := base64.StdEncoding.DecodeString(os.Args[2])
	var req struct {
		ID string
		Options
	}
	need(e == nil && len(raw) < 16384 && json.Unmarshal(raw, &req) == nil, "参数无效")
	id := req.ID
	p, exists := db.Items[id]
	need(exists || id == "", "订阅不存在")

	switch op {
	case "dns":
		need(exists, "订阅不存在")
		output(originalDNS(p))
		return
	case "select":
		need(exists, "请选择 DNS 来源")
		db.Active = id
	case "delete":
		need(exists, "订阅不存在")
		delete(db.Items, id)
	case "save", "update":
		if op == "save" {
			o := req.Options
			o.Name = strings.TrimSpace(o.Name)
			need(o.Name != "" && len(o.Name) <= 160, "名称不能为空或过长")
			if o.URL == "" {
				o.URL = p.URL
			}
			need(validAgent(o.UserAgent), "User-Agent 须为至多 256 字节的可打印 ASCII 字符")
			o.UserAgent = strings.TrimSpace(o.UserAgent)
			exclusions(o.Exclude)
			if o.URL != p.URL || o.UserAgent != p.UserAgent {
				p.Raw = ""
			}
			p.Options = o
			if !exists {
				need(len(db.Items) < 20, "最多 20 个订阅")
				id = fmt.Sprint(time.Now().UnixNano())
			}
		} else {
			need(exists, "请先保存订阅")
		}
		if p.Raw == "" || op == "update" {
			p.Raw, p.Usage = fetch(p.URL, p.UserAgent)
			p.Updated = time.Now().UTC().Format(time.RFC3339)
		}
		db.Items[id] = p
	default:
		need(false, "未知操作")
	}
	db.primary()
	stageSubscriptions(db)
}

func stageSubscriptions(db DB) {
	write("subs.next", db)
	write("subs.pending", db)
	fmt.Println("restart")
}
func write(path string, v DB) {
	b, e := json.Marshal(v)
	need(e == nil && os.WriteFile(path, b, 0600) == nil, "写入失败")
}
