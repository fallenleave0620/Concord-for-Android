# Concord Root v0.8.0 · Android arm64 测试版

## 升级

从 v0.7.1 或更早升级需要重启一次。原因是持久化目录、缓存路径和守护进程工作目录变更。旧版运行期间不搬动文件。之后同目录格式版本继续支持热升级，核心会短暂停启，连接可能中断。失败按安装日志处理。

## 目录

```text
/data/adb/concord-root/
├── config.yaml       # 唯一持久化设置，权限 0600
├── runtime/          # 启动快照、PID、锁、日志、生成的运行 YAML
├── cache/            # 核心缓存、官方面板、规则提供者
└── backups/legacy/   # 一次性迁移保留的旧文件
```

config.yaml 包含 schema、mode、secret、apps、cn、subscriptions 和 profile。profile 是保留注释和策略顺序的原始 Clash YAML 文本，subscriptions 保存原始订阅及各自覆写。不要把含链接、密钥的文件分享出去。修改前备份，修改后通过 WebUI 重启服务以读取。没有配置监视进程。

首次开机迁移旧 mode、secret、apps、cn.state、subs.json 和 profile.yaml，原件搬到 backups/legacy。缓存仍可复用。迁移不访问真实订阅、不改变 SELinux。非法模式、未知字段、重复 YAML 键、非法密钥或名单会拒绝加载，不会当 shell 执行。

runtime 内的 mode、secret、subs.json、profile.yaml 是兼容脚本的自动快照，不是配置来源。用户保存设置时通过校验原子写回 config.yaml。手动修改 config.yaml 后需启动/重启才应用；不要同时手工编辑和在 WebUI 保存。

## 接管方式

默认 TUN，另有 TProxy 双栈 TCP/UDP、Redir IPv4 TCP、Mixed 手动 HTTP/SOCKS5。Mixed 端口 127.0.0.1:7890 所有模式开放，无认证，仅本机可连。控制 API 127.0.0.1:9090，Zashboard 为 /ui/，密钥通过 WebUI 查看。不要同时启用 NetProxy 等透明代理。

只接管主用户普通应用 UID 10000–99999，不接管系统保留 UID、Root、热点及常见局域网。系统/用户列表可筛选，共享 UID 一起生效。TUN、TProxy、Redir 支持应用名单，Mixed 隐藏。

TUN 使用 ccord0、表 20883、优先级 8843。TProxy 使用表 20884、优先级 8844、标记 0x40000000/0x40000000，IPv4 127.0.0.1:7893、IPv6 [::1]:7894。要求内核双栈 TPROXY、owner、MARK 和策略路由。CN 绕过发生在核心规则之前，默认关闭，支持手动更新及回滚。更新会重启运行中的服务，以同步核心 IP 规则。

## 订阅、分组与 DNS

WebUI 添加可信 HTTPS 完整 Clash YAML，要求 curl，最多 20 份、每份 4 MiB。订阅全部聚合，支持独立 DNS 覆写和 DNS 主来源。默认遵循机场 DNS，保留私有解析和策略顺序，单实例冲突主来源优先。原始组、分流规则被模块统一规则替换。

Proxy 为 select，包含各地区 Smart 与 DIRECT。纯动态 Provider 额外使用不限制地区的“全部节点”Smart 作为默认，避免只有日本节点时误选空香港组。空组 REJECT，不静默直连。明确引用原机场已删除代理组/节点的 DNS #fragment 映射为 Proxy，真实接口名与传输参数保留。

静态及动态节点过滤 剩余、到期、到期 间、官网、ExpireAt、流量、重置、订阅、Traffic、Expire、Website，英文忽略大小写。

模块默认 DNS 使用国内阿里/DNSPod DoH，国外 Cloudflare/Google DoH 经 #Proxy。IP 形式 HTTPS 引导解析在 Concord v0.1.1+3 合法。未添加节点时 Proxy 只有 DIRECT，国外 DoH 可达性取决于网络。机场自己的 DNS 不被强制替换。

默认分流使用离线国内域名、境外域名和 CN IPv4/IPv6，局域网先直连，国内域名直连，境外域名代理，CN IP 直连，最终 Proxy。IP no-resolve 不主动解析仅有域名的请求。Fake-IP 不保证命中内核 CN IP 绕过。

## 管理与诊断

```sh
su
C=/data/adb/modules/concord_root/ctl.sh
sh $C status
sh $C start
sh $C stop
sh $C restart
sh $C check
sh $C mode tun
sh $C mode tproxy
sh $C mode redir
sh $C mode mixed
sh $C key
```

runtime/boot.log 为启动日志，runtime/core.log 为核心日志，runtime/check.log 为配置预检，runtime/upgrade.log 为升级日志。停用模块并重启可恢复不接管网络。卸载保留配置与日志。

KernelSU updateJson 指向 magisk-module/update.json，管理器通过 versionCode 检查。面板每次打包取 Zephyruso/zashboard 最新正式 Release，完整 dist.zip 并验证 SHA-256，不用本地构建。

## 验证边界

已做离线单元/模拟网络、迁移、热升级、订阅和脚本语法测试。配置有效性对照 Concord v0.1.1+3 源码与结构测试；本版未操作手机，没有完成新版真机启动、上游 DNS 可达性或功耗验证。
