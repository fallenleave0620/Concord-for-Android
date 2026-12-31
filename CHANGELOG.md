# Concord for Android v1.0.4 · arm64

- TUN / TProxy 分应用模式默认开启共享系统 DNS，使用真实 IP；未接管应用也会共享解析。保留已明确保存的关闭选项。
- WebUI 首页不再枚举全部应用，进入应用页后分批渲染，减少切页与勾选卡顿。
- TProxy 优先识别已启用的 IPSET LKM For GKI Devices，诊断显示命令路径与接口状态；不可用时仍可回退。
- 更新中文模块简介。v1.0.x 同代保留配置；从 v0.x 升级请先备份，重启后重置并重新添加订阅。

# Concord for Android v1.0.3 · arm64

- TUN / TProxy 增加 Android 系统 DNS 接管、节点解析回环保护及诊断。黑白名单默认不接管共享解析；如仍解析异常，停服后到「更多 → 网络设置」开启共享系统 DNS。此时使用真实 IP，未接管应用也会受共享解析影响。
- IPv6 默认关闭，核心 DNS 不返回 AAAA；系统 IPv6 仍可能直连。
- TProxy 兼容缺少 xt_addrtype 的内核，修复回包标记环路。国内绕过优先 ipset，不可用时回退 iptables 分桶，不加载 LKM。
- v1.0.x 同代升级保留配置；从 v0.x 升级需要重启，旧数据隔离备份，需重新添加订阅。关键路径已临时验证，完整安装包尚待真机验收。

# Concord for Android v1.0.2 · arm64

- 原 Concord Root 更名为 Concord for Android。模块 ID、数据目录、更新地址和文件名格式不变，v1.0.x 可直接覆盖更新，无需卸载。
- 新增预发布后自动校验公开 ZIP、再切换 KernelSU 清单的流程。更新维护指南和排障入口。
- 兼容旧版原厂模板的 TProxy 分流，不覆盖手改配置。预发布版尚未真机验收。

**从 v0.x 升级必须重启一次，旧配置不再自动导入。** 首次重启会把旧配置、订阅、名单、规则和缓存隔离到 `/data/adb/concord-root/backups/reset-*/previous/`，保留已有备份与独立日志。新配置默认 TUN，重新生成面板密钥，请重新添加订阅。安装前请另行备份；旧存档含敏感信息，不要分享或整目录回填。仅跨配置代次重置，同代小更新保留设置。

# Concord Root v1.0.1 · arm64

**从 v0.x 升级必须重启一次，旧配置不再自动导入。** 首次重启会把旧配置、订阅、名单、规则和缓存隔离到 `/data/adb/concord-root/backups/reset-*/previous/`，保留已有备份与独立日志。新配置默认 TUN，重新生成面板密钥，请重新添加订阅。安装前请另行备份；旧存档含敏感信息，不要分享或整目录回填。仅跨配置代次重置，同代小更新保留设置。

- v1.0.0 同代升级保留配置。新增内存保护选项，默认遵循已有配置，不自动强制断连。
- 在「更多」调整订阅 Smart 测速间隔、选路容差；停止核心后保存，再启动。
- 按需查看进程 RSS、峰值、运行时间和脱敏压力事件。事件统计以可见日志为准。
- 预发布版，尚未真机验收。

# Concord Root v1.0.0 · arm64

**从 v0.x 升级必须重启一次，旧配置不再自动导入。** 首次重启会把旧配置、订阅、名单、规则和缓存隔离到 `/data/adb/concord-root/backups/reset-*/previous/`，保留已有备份与独立日志。新配置默认 TUN，重新生成面板密钥，请重新添加订阅。安装前请另行备份；旧存档含敏感信息，不要分享或整目录回填。仅跨配置代次重置，同代小更新保留设置。

- `settings.yaml` 管理接管模式、名单、TProxy 绕过和面板密钥；`config.yaml` 是无订阅时的标准 Clash 配置。
- 订阅和日志分别移入 `subscriptions/` 和 `logs/`。程序仍安装在模块目录，不在用户目录部署脚本。
- 按功能拆分控制脚本，独立组织 WebUI、工具和测试，沿用已验证的 Root TUN 核心。

- 管理页改为概览、订阅、应用、更多；支持暂停恢复、运行指标、诊断、日志摘要和配置备份恢复。
- 订阅显示可用套餐信息，支持自定义请求标识和过滤；应用支持图标及筛选批量选择。

# Concord Root v0.9.0 · arm64

从 v0.8.0 或更早版本升级后，请重启手机一次。保留 `/data/adb/concord-root/config.yaml`，修改前请备份，不要公开密钥或订阅地址。

- 分应用名单优先显示系统应用名，支持名称、包名、UID 搜索。
- 默认使用 GeoSite + GeoIP；仅 TProxy 使用 IPv4/IPv6 CN 网段。保留自定义模板。
- 程序资源归入 internal，配置增加中文说明。许可随 ZIP 分发，不安装到手机。
- GitHub Actions 复用已校验的 Release 补丁核心并构建模块。预发布版，尚未真机验收。

# Concord Root v0.8.0 · arm64

统一 config.yaml，隔离 runtime/cache/backups，启动及显式保存时解析，守护循环不读 YAML。旧版升级需重启一次，保留迁移备份。严格校验与原子保存。修正纯 Provider 空组、原 DNS 组引用以及 CN 列表同步。未进行本版真机验证。

# Concord Root v0.7.1 · arm64

修复应用列表、CN 状态查询误入命令帮助分支。启动时将核心与监控进程从管理器应用 cgroup 分离，避免一并冻结或回收；若系统拒绝分离，请通过开机服务启动。连续三次未检测到 TUN 才回收。异常消失后升级会核实旧 PID、网卡和进程状态，避免误清理。未修改系统安全策略。

# Concord Root v0.7.0 · arm64

- 过滤静态和动态订阅中的流量、到期及官网提示，保留同地址的真实节点。
- 默认使用国内外 DoH；保留订阅自带 DNS。离线国内 / 境外域名集、双栈中国大陆地址集分流。
- 分应用列表可按全部、用户、系统筛选，保留共享 UID 联动与系统保留 UID 保护。
- 仅更新未修改的旧默认配置。首次安装仍需重启，升级支持尝试热替换。

# Concord Root v0.6.0 · arm64

同 ID 从 v0.5.0 起可尝试热升级。运行中会短暂停启核心，停止状态不自动启动。安装提示 Updated live 时重新打开 WebUI 即可；首次安装或无法安全替换时按提示重启。
重要：所有已保存的远程订阅（含之前未启用的）都会参与聚合，升级前请移除不可信或不再使用的来源。原机场分组与分流规则不再生效，常用内网直连，其他默认走 Proxy。
Proxy 为 select，包含香港、台湾、日本、美国、新加坡、其他地区的 smart 组及 DIRECT。保留每个订阅独立 DNS 覆写，原活动订阅优先作为 DNS 主来源。无订阅才使用本地配置。

# Concord Root v0.5.0 · arm64

新增订阅页，支持导入可信 HTTPS 完整 Clash/Mihomo YAML、更新单项或全部、切换和删除。默认遵循远程 DNS，可按订阅覆写；可分别保留域名策略、节点 DNS、Fake-IP 过滤及 fallback-filter。TProxy CN 绕过与 Fake-IP 同时启用时提示。

保留原本地配置。需要支持 HTTPS 的 curl。运行中切换或更新当前订阅将重启服务，失败尝试恢复。此版本为测试版。

# Concord Root v0.4.0 · arm64

底部导航：概览、应用、绕过、面板。仅 TProxy 显示绕过，Mixed 隐藏应用。
新增 IPv4 / IPv6 中国大陆目标 IP 独立直连开关，默认关闭。内置双栈 CIDR，支持手动更新。开启后命中地址不进 Concord，可能绕过原有代理规则。
手机更新需要可用的 HTTPS curl，加载需要对应的 iptables-restore / ip6tables-restore。请先停用其他透明代理。尚未在 Android 真机验证。

# Concord Root v0.3.0 · arm64

Material 风格 KernelSU 控制页，适配系统深浅色。TUN、TProxy、Redir 支持主用户分应用代理，Mixed 隐藏名单。默认全部接管，按包名或 UID 搜索。运行中保存会重启服务，失败尝试恢复。Redir 仅 IPv4 TCP。

升级保留配置与密钥。切换或安装应用后请重启服务重新解析 UID。

# Concord Root v0.2.0 · arm64

新增 TProxy 双栈 TCP/UDP（本机主用户普通应用），支持 KernelSU WebUI 和命令行切换。

新装仍默认 TUN；升级保留配置、模式和控制器密钥。TProxy 需要 IPv4/IPv6 TPROXY、MARK、owner 和 addrtype 支持。

内置 Concord v0.1.1+3 Root TUN 与官方 Zashboard v3.30.0。启用管理器在线更新。

实验版，未在真机验证。先停用其他透明代理、VPN 和 NetProxy，再安装并重启；异常时禁用模块并重启。
