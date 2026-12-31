# Concord Root v0.2.0 · arm64

新增 TProxy 双栈 TCP/UDP（本机主用户普通应用），支持 KernelSU WebUI 和命令行切换。

新装仍默认 TUN；升级保留配置、模式和控制器密钥。TProxy 需要 IPv4/IPv6 TPROXY、MARK、owner 和 addrtype 支持。

内置 Concord v0.1.1+3 Root TUN 与官方 Zashboard v3.30.0。启用管理器在线更新。

实验版，未在真机验证。先停用其他透明代理、VPN 和 NetProxy，再安装并重启；异常时禁用模块并重启。
