# Concord for Android v1.0.8 · Android arm64 测试版

在 KernelSU 的「概览」启动或暂停代理，在「订阅」合并节点，在「应用」设置黑白名单。需要排查连接问题时，到「更多」查看运行时配置、DNS 接管状态和脱敏日志。

原名 Concord Root。模块 ID 仍为 `concord_root`，请原地更新，不要先卸载。v1.0.x 同代保留配置；从 v0.x 升级请先看下方「升级与恢复」。

## 三步上手

1. 安装后重启，在 KernelSU 打开 Concord。请先停用其他透明代理或 VPN。
2. 在「订阅」填写名称与可信 HTTPS 链接，保存后会校验并合并。没有订阅时用本地配置，默认模板无代理节点。
3. 在「概览」启动，打开代理面板选择节点。运行中修改订阅可能短暂重启。核心在线不代表节点或外网可达。

## 日常操作

- **更多 → 运行时配置**：按需读取当前核心启动时的 YAML 摘要与运行标记，暂停时仍可查看。显示监听端口、DNS、IPv6、TUN、内存保护、首个 Smart 组参数和规则统计。只展示安全字段，不输出原始订阅、节点或密钥。停服不展示残留文件。面板临时变更、动态节点和实际选择以 Zashboard 为准；本页不代表网络连通性。

- **更多 → 服务设置 → 开机自启**：默认开启（`settings.yaml` 中 `autostart: true`）。运行、暂停和停止时均可修改，只影响下次开机。关闭后仍可在概览手动启动；手动停止不会关闭自启。

- **暂停代理**：仅暂停普通应用的新流量接管，不退出核心，不关本地端口。已建立连接、应用手动代理和 DNS 缓存不会强制重置。暂停期间先恢复或停止再修改设置；Mixed 不提供此功能。
- **应用**：默认用户应用，按需加载名称和图标。全选、反选、取消选中只作用于当前筛选，清空全部覆盖所有筛选。共享 UID 联动，低 UID 不可选。已卸载分类也可能包含系统暂时无法识别的包。
- **订阅**：高级设置支持 User-Agent、额外排除关键词（逗号分隔，按文字匹配）和 DNS 覆写。仅从本次下载最终响应头读取套餐用量和到期日；未提供则不显示。静态计数不包括尚需远程加载的节点。
- **更多 → 维护工具**：检查配置在独立目录预检，不替换运行配置。诊断按需检查进程、监听、规则、文件和常见冲突，不测外网。展开运行日志可查最近两次核心运行、启动、配置校验及升级。「启动与守护」记录服务就绪、暂停、恢复、停止及主要启动失败阶段的时间。按需读取文件末尾 256 KiB 内最多 1200 行，最新在前，连续相同事件合并，分别保留最近 30 组警告/错误及 90 组信息。可按类别和关键词筛选后复制。目标编号仅用于本次对照，不输出原始地址、节点名称或凭据。没有分流记录时请核对日志级别；分流不等于请求成功。
- **更多 → 备份与恢复**：手动备份保存在 `backups/`，包含两份 YAML、订阅、CN 槽位，不含自定义数据库、缓存和日志。恢复须先停服，当前配置必须能通过结构校验，恢复前自动备份；原 CN 槽已轮换时回退内置。恢复后检查配置再启动。不要将备份分享给他人。

## 内存保护和 Smart 调优

在「更多」中查看或调整。先停止核心（暂停接管不等于停止），保存后检查配置，再启动。v1.0.0 升级不重置，未设置调优参数时保持现有行为。

- **遵循配置**：模块不强制添加内存选项。**关闭**：显式关闭核心内存保护。**温和**：上报压力并回收可释放的内存池，不主动断开连接。**主动保护**：高压时可能断开连接、重置会话与 DNS，谨慎使用。
- 限制和余量单位为 MiB。限制 0 按系统可用内存判断；正数按进程内存判断，并非硬上限。固定阈值下，安全余量必须小于进程阈值的 1/4，或设为 0 使用默认值。建议从温和模式、两项均为 0 开始。保护不能防止 Android 杀进程。
- Smart 间隔（秒）控制订阅聚合智能组的测速周期；容差（毫秒）越大，当前节点越容易保留。默认 300 秒、0 毫秒。不会改写本地自定义组或策略。
- 统计按需读取进程 RSS、峰值、系统可用内存和运行时间。事件仅反映当前或最近一次核心日志尾部的记录，重启、日志轮换和日志级别都会影响计数；恢复事件为 info 级别。没有事件不代表未发生压力。

## 手动修改配置

进入 `/data/adb/concord-root/`。先备份，编辑后保持文件权限 0600，使用 WebUI 重启服务。不要同时在 WebUI 保存。

| 我要修改 | 文件和字段 |
| --- | --- |
| 接管模式 | `settings.yaml` → `mode`：`tun`、`tproxy`、`redir` 或 `mixed` |
| 黑白名单 | `settings.yaml` → `apps.policy`：`all` 全部、`deny` 黑名单、`allow` 白名单；`apps.packages` 填包名，白名单不能为空 |
| TProxy 国内网段提前绕过 | `settings.yaml` → `bypass.ipv4` 和 `bypass.ipv6`，布尔值，默认都为 `false` |
| 面板密钥 | `settings.yaml` → `controller.secret`，保留自动生成的 48 位小写十六进制值 |
| 本地节点、DNS、代理组、分流 | `config.yaml`，直接写 Clash YAML，不需要外层 `profile` 包装或额外缩进 |
| 机场订阅和独立 DNS | WebUI 的订阅页。有订阅时使用聚合配置；删除全部订阅后恢复本地配置 |

例如只让微信绕过代理，修改 `settings.yaml` 中已有的 `apps` 段，其他字段保持不变：

```yaml
apps:
  policy: deny
  packages:
    - com.tencent.mm
```

`config.yaml` 中的 `mode: rule` 是核心规则模式，不是模块接管模式。不要重复添加由模块生成的端口、面板、密钥、监听器和 TUN 字段。生成的运行配置不会写回本地 Clash 配置。

## 更新 Concord 代理核心

在「更多 → Concord 核心」手动检查 `fallenleave0620/concord` 的最新正式 Release。只使用 `android-arm64-v…` 下的 `concord-android-arm64`，不读取模块 Pre-release。需要设备 curl 能直接连接 GitHub；停止代理后若无法下载，原核心不会被替换。

停止服务后核对来源、标签和 SHA-256，确认后才下载。模块会重新核对 GitHub 摘要、文件大小、Android arm64 ELF 和配置，再切换版本。摘要可检测文件损坏或检查后发生的变化，不是独立签名。新程序将以 Root 权限运行，只安装你信任的版本。

**安装后回到「概览」启动服务**，再检查运行状态和实际连接。TUN、TProxy、Redir 和 Mixed 均可使用新版核心。安装时会检查 `CONCORD_ROOT_TUN` 标记，并用当前模式预检配置。

| 遇到的情况 | 如何处理 |
| --- | --- |
| 提示未检测到 Root TUN 补丁 | 原核心未更改。即使当前不用 TUN，新安装也要求补丁。请等带补丁的正式版，不要手动覆盖文件。 |
| 已安装旧版普通 CLI | TProxy、Redir、Mixed 仍可使用；切换到 TUN 时自动使用内置核心。 |
| 首次启动时进程退出、端口或 TUN 网卡未就绪 | 模块会尝试回退并重启。查看启动日志和核心版本，确认是否恢复。 |
| 服务已就绪但网络不通 | 不会仅因外网不可达自动回退。先检查节点、DNS 和规则；需要时停服，选择「恢复内置核心」，再启动。 |

独立核心保存在用户数据的 `cores/`，同代模块升级保留，不纳入配置备份。恢复内置会清除两个独立核心槽位，不是切换到上一个下载版本。

## 升级与恢复

**从 v0.x 升级必须重启一次，旧配置不再自动导入。** 首次重启会把旧配置、订阅、名单、规则和缓存隔离到 `/data/adb/concord-root/backups/reset-*/previous/`，保留已有备份与独立日志。新配置默认 TUN，重新生成面板密钥，请重新添加订阅。安装前请另行备份；旧存档含敏感信息，不要分享或整目录回填。仅跨配置代次重置，同代小更新保留设置。重置失败请查看 `logs/boot.log`，保留存档，修复后重启重试。

同代覆盖安装前先恢复暂停的接管，或停止服务。看到「已安排后台热更新」仅表示已排队；请勿立即重启或重复安装。管理器退出并写入更新标记后，后台再等 3 秒，预检通过才切换目录。原来运行中的代理会短暂断开并重新启动，原来停服的保持停服。重新打开 WebUI，在升级日志确认「热升级完成」。等待管理器超时（60 秒）或回退成功后可重启应用暂存版；若提示恢复不完整，请先检查安装目录。首次安装及跨代升级仍须重启。

```text
/data/adb/concord-root/
├── settings.yaml    # 模块设置
├── config.yaml      # 本地 Clash 配置
├── subscriptions/   # 订阅与覆写，交给 WebUI 管理
├── rules/           # 可选的自定义 Geo 数据
├── logs/            # 启动、核心、预检和升级日志
├── runtime/         # 自动快照、运行配置、PID、锁和路由状态
├── cache/           # 核心缓存、官方面板和规则提供者
└── backups/         # 隔离存档与手动备份
```

不要修改运行快照。设置、订阅、运行配置及备份可能包含敏感信息，不要公开分享。

## 自定义规则库

在 `rules/` 中放置可信的 `GeoSite.dat` 或 `geoip.metadb`，文件名区分大小写。重启服务后按文件覆盖；没有提供的文件仍使用内置版本。TProxy 只使用 GeoSite 和 CN 双栈网段，不读取 GeoIP。不要放置空文件、目录或软链接。移走自定义文件并重启即可恢复内置规则。

## 接管方式

IPv6 总开关在 **更多 → 网络设置**，停服后修改，再启动。`settings.yaml` 顶层 `ipv6` 缺省为 `false`；覆盖运行配置的 `ipv6` 和 `dns.ipv6`，保留本地原文和订阅 DNS 服务器。关闭时 TUN 和 TProxy 仅接管 IPv4，Concord DNS 不返回 AAAA；并不关闭系统 IPv6，应用自带 DNS、私人 DNS 或 IPv6 字面地址仍可能直连。开启后使用双栈，Redir 仍只接管 IPv4 TCP，Mixed 仍不自动接管。

### 系统 DNS 接管与 TProxy 兼容性

- TUN / TProxy 启动时检查核心 TCP、UDP 1053 监听。IPv4 明文 DNS 走独立 OUTPUT 链转到 127.0.0.1:1053；仅匹配接管 UID，排除 127/8。Redir、Mixed 不加 DNS 规则。
- 全应用自动处理系统代查。黑白名单下共享系统 DNS 默认开启（缺省值为 true，已保存的 false 不会被覆盖）。停服后可在「更多 → 网络设置」关闭；关闭后系统代查可能绕过代理并导致部分网站无法访问。共享会影响绕过应用的解析，分应用下强制 redir-host 避免给它们返回 Fake-IP。应用自带 DoH、私人 DNS 和缓存不受此开关控制。
- 针对 Ace 3V 上观察到的 UID 0 + 0xf0000/0xf0000 解析标记，仅接管带该标记的系统明文 DNS，不拦截普通 Root 上游。双栈 DNS 网络上，对检测到的系统 IPv6 解析器快速拒绝该类 53 请求，让系统改用 IPv4。IPv6-only 或识别失败时不做拒绝。网络变化后重启服务重新检测；其他系统不一定使用相同标记。
- 运行配置拒绝显式回指本机 1053 的 DNS 上游，节点引导避免自动选择经 Proxy 的服务器。自定义节点解析仍需提供能独立直连的上游。
- TProxy 在 addrtype 不可用时改用 lo 绕过本机；本机投递时清除模块标记位，避免 tcp_fwmark_accept 引起回包环路。更多页可查看上次失败阶段、已注册内核扩展和本轮 DNS 规则命中数。命中不等于解析成功；仅加载内核模块而没有 ipset 命令时仍回退分桶。

TProxy 国内提前绕过按地址族优先使用已启用的 IPSET LKM For GKI Devices（`/data/adb/modules/ipset/bin/ipset`），其次查找系统 ipset。使用 ipset（hash:net）与 xt_set；命令、内核能力或导入不可用时自动回退到 iptables 分桶。「更多 → 内核扩展与 DNS 状态」显示命令路径与查询结果。模块不加载 .ko；若 LKM 较晚就绪，请重启 Concord 重新选择绕过方式。IPv6 关闭时保留国内 IPv6 绕过偏好但不下发 IPv6 接管规则。

默认 TUN，另有 TProxy TCP/UDP、Redir IPv4 TCP、Mixed 手动 HTTP/SOCKS5。Mixed 端口 127.0.0.1:7890 所有模式开放，无认证，仅本机可连。控制 API 127.0.0.1:9090，Zashboard 为 /ui/，密钥通过 WebUI 查看。不要同时启用 NetProxy 等透明代理。

只接管主用户普通应用 UID 10000–99999，不接管系统保留 UID、Root、热点及常见局域网。首次进入应用页时通过 Android PackageManager 读取系统显示名，可按名称、包名或 UID 搜索。读取失败时显示常用别名或包名。系统/用户列表可筛选，共享 UID 一起生效。TUN、TProxy、Redir 支持应用名单，Mixed 隐藏。

TUN 使用 ccord0、表 20883、优先级 8843。TProxy 使用表 20884、优先级 8844、标记 0x40000000/0x40000000，IPv4 127.0.0.1:7893、IPv6 [::1]:7894。要求对应地址族的内核 TPROXY、owner、MARK 和策略路由。CN 绕过发生在核心规则之前，默认关闭，支持手动更新及回滚。更新会重启运行中的服务，以同步核心 IP 规则。

## 订阅、分组与 DNS

“全部更新”会依次下载所有来源，全部下载并通过合并校验后统一应用，在线时正常只重启一次。某个来源无法下载或合并校验失败时保留原订阅，可单独更新其他来源。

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
sh $C metrics
sh $C diagnose
sh $C log boot
sh $C start
sh $C pause
sh $C resume
sh $C stop
sh $C restart
sh $C check
sh $C mode tun
sh $C mode tproxy
sh $C mode redir
sh $C mode mixed
sh $C key
```

logs/boot.log 为启动日志，logs/core.log 为核心日志，logs/check.log 为配置预检，logs/upgrade.log 为升级日志。停用模块并重启可恢复不接管网络。卸载保留配置与日志。

构建应用名称助手需设置 ANDROID_HOME 或 ANDROID_SDK_ROOT，安装 JDK、Android SDK Platform 和 Build Tools。打包时从 MetaCubeX/meta-rules-dat 获取 GeoSite 和 GeoIP。

KernelSU updateJson 指向 magisk-module/update.json，管理器通过 versionCode 检查。面板每次打包取 Zephyruso/zashboard 最新正式 Release，完整 dist.zip 并验证 SHA-256，不用本地构建。

## 验证边界

v1.0.3 在一加 Ace 3V 上实测：TUN 黑名单、IPv6 关闭、共享系统 DNS 开启时，国内外五站 HTTPS 对照测试通过。此结果不覆盖 UDP、换网、长时间熄屏、功耗及 v1.0.4 以来的新增改动。
