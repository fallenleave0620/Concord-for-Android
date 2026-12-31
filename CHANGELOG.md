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
