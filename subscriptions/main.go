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
	Override, DropPolicy, DropProxy, DropFilter, DropFallback            bool
}
type Profile struct {
	Options
	Raw, Updated string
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
func fetch(link string) string {
	u, e := url.Parse(link)
	need(e == nil && u.Scheme == "https" && u.Hostname() != "" && u.User == nil && !strings.ContainsAny(link, "\"\\\r\n\t "), "请填写有效 HTTPS 订阅地址")
	// Keep bearer URLs out of curl argv and diagnostics. Never run downloaded content.
	c := exec.Command("curl", "-q", "-fsSL", "--globoff", "--proto", "=https", "--proto-redir", "=https", "--max-redirs", "3", "--max-time", "25", "--max-filesize", "4194304", "-A", "clash.meta", "-K", "-")
	c.Stdin = strings.NewReader(`url = "` + link + "\"\n")
	r, e := c.StdoutPipe()
	need(e == nil && c.Start() == nil, "需要支持 HTTPS 的 curl")
	b, e := io.ReadAll(io.LimitReader(r, limit+1))
	r.Close()
	err := c.Wait()
	need(e == nil && err == nil && len(b) > 0 && len(b) <= limit && utf8.Valid(b), "订阅下载失败，请检查地址、网络、证书及大小（4 MiB）")
	return string(b)
}
func main() {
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
		if len(db.Items) > 0 {
			fmt.Print(aggregateMode(db, mode))
		} else if mode == "tproxy" {
			profile, err := os.ReadFile("profile.yaml")
			need(err == nil, "无法读取本地配置")
			if string(profile) == defaultsYAML {
				fmt.Print(encodeProfile(routingDefaults(mode)))
			}
		}
		return
	}
	if op == "list" {
		items := map[string]any{}
		for id, p := range db.Items {
			o := p.Options
			u, _ := url.Parse(o.URL)
			o.URL = ""
			items[id] = map[string]any{"settings": o, "host": u.Hostname(), "updated": p.Updated, "fake": fake(p), "fallback": originalDNS(p) == nil}
		}
		output(map[string]any{"fake": db.Active != "" && fake(db.Items[db.Active]), "active": db.Active, "items": items})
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
			if o.URL != p.URL {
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
			p.Raw = fetch(p.URL)
			p.Updated = time.Now().UTC().Format(time.RFC3339)
		}
		db.Items[id] = p
	default:
		need(false, "未知操作")
	}
	db.primary()
	write("subs.next", db)
	write("subs.pending", db)
	fmt.Println("restart")
}
func write(path string, v DB) {
	b, e := json.Marshal(v)
	need(e == nil && os.WriteFile(path, b, 0600) == nil, "写入失败")
}
