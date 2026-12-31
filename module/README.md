# Concord Root v0.9.0 · Android arm64 测试版

## 手改只看这里

**只改 `/data/adb/concord-root/config.yaml`**。先备份，保持权限 0600；不要同时在 WebUI 保存。修改后用 WebUI 重启服务。

| 想改什么 | 在配置中找 |
| --- | --- |
| 接管模式 | 顶层 `mode`：`tun`、`tproxy`、`redir` 或 `mixed` |
| 分应用 | `apps.policy`：`all` 全部、`deny` 黑名单、`allow` 白名单。`apps.packages` 填包名列表，例如 `[com.tencent.mm]` |
| TProxy 国内网段提前绕过 | `cn.flags`：`"00"` 关闭、`"10"` 仅 IPv4、`"01"` 仅 IPv6、`"11"` 双栈 |
| 本地 DNS、节点和规则 | 没有订阅时修改 `profile: |` 下的 Clash 配置，保留缩进。有订阅时使用聚合配置，请在 WebUI 管理订阅和 DNS |

`/data/adb/modules/concord_root/` 是程序目录，升级时会替换。`ctl.sh` 是控制入口，`webroot/` 是管理页，`internal/` 收纳程序、规则、面板和模板。不要修改模板或运行快照。

## 升级

从旧的平铺模块目录（含 v0.8.0）首次升级需重启手机一次，已有统一配置无需搬迁。同布局版本仍支持热升级。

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

只接管主用户普通应用 UID 10000–99999，不接管系统保留 UID、Root、热点及常见局域网。首次进入应用页时通过 Android PackageManager 读取系统显示名，可按名称、包名或 UID 搜索。读取失败时显示常用别名或包名。系统/用户列表可筛选，共享 UID 一起生效。TUN、TProxy、Redir 支持应用名单，Mixed 隐藏。

TUN 使用 ccord0、表 20883、优先级 8843。TProxy 使用表 20884、优先级 8844、标记 0x40000000/0x40000000，IPv4 127.0.0.1:7893、IPv6 [::1]:7894。要求内核双栈 TPROXY、owner、MARK 和策略路由。CN 绕过发生在核心规则之前，默认关闭，支持手动更新及回滚。更新会重启运行中的服务，以同步核心 IP 规则。

## 订阅、分组与 DNS

WebUI 添加可信 HTTPS 完整 Clash YAML，要求 curl，最多 20 份、每份 4 MiB。订阅全部聚合，支持独立 DNS 覆写和 DNS 主来源。默认遵循机场 DNS，保留私有解析和策略顺序，单实例冲突主来源优先。原始组、分流规则被模块统一规则替换。

Proxy 为 select，包含各地区 Smart 与 DIRECT。纯动态 Provider 额外使用不限制地区的“全部节点”Smart 作为默认，避免只有日本节点时误选空香港组。空组 REJECT，不静默直连。明确引用原机场已删除代理组/节点的 DNS #fragment 映射为 Proxy，真实接口名与传输参数保留。

静态及动态节点过滤 剩余、到期、到期 间、官网、ExpireAt、流量、重置、订阅、Traffic、Expire、Website，英文忽略大小写。

模块默认 DNS 使用国内阿里/DNSPod DoH，国外 Cloudflare/Google DoH 经 #Proxy。IP 形式 HTTPS 引导解析在 Concord v0.1.1+3 合法。未添加节点时 Proxy 只有 DIRECT，国外 DoH 可达性取决于网络。机场自己的 DNS 不被强制替换。

默认模板和聚合订阅使用离线 GeoSite（cn、geolocation-!cn）分流域名。TUN、Redir、Mixed 使用 GeoIP（geoip.metadb）；仅 TProxy 使用 ipv4-cn-ip、ipv6-cn-ip，即使内核提前绕过关闭也用于核心分流。手改的本地模板不自动替换。顺序为：局域网先直连，国内域名直连，境外域名代理，CN IP 直连，最终 Proxy。IP no-resolve 不主动解析仅有域名的请求。Fake-IP 不保证命中内核 CN IP 绕过。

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

构建应用名称助手需设置 ANDROID_HOME 或 ANDROID_SDK_ROOT，安装 JDK、Android SDK Platform 37.2 和 Build Tools 37.0.0。打包时从 MetaCubeX/meta-rules-dat 获取 GeoSite 和 GeoIP。

KernelSU updateJson 指向 magisk-module/update.json，管理器通过 versionCode 检查。面板每次打包取 Zephyruso/zashboard 最新正式 Release，完整 dist.zip 并验证 SHA-256，不用本地构建。

## 验证边界

已做离线单元/模拟网络、迁移、热升级、订阅和脚本语法测试。配置有效性对照 Concord v0.1.1+3 源码与结构测试；本版未操作手机，没有完成新版真机启动、上游 DNS 可达性或功耗验证。
