# Concord Root 0.5.0 · Android arm64 测试版

自用目标：一加 Ace 3V / android14-6.1 / Magisk 或 KernelSU。未在手机上实测。
先停用 NetProxy、其他透明代理、自启服务和 VPN，再在管理器中从本地安装 ZIP 并重启。无需刷入 recovery。模块不更改 SELinux，也不下载可执行文件。

## 启动与面板

开机完成后等待 5 秒启动；默认 tun。首次只带 DIRECT，不提供代理服务或陌生节点。
KernelSU 打开模块 WebUI，可切换模式、启停、查看密钥及打开 Zashboard。Magisk 用 Action 或直接用浏览器打开 http://127.0.0.1:9090/ui/ 。
后端类型 Clash，http，主机 127.0.0.1，端口 9090；密钥每次全新安装随机生成，在 Root 终端读取。Zashboard 与 Root 控制页分开，勿把密钥写入 URL 或发送给别人。
```sh
su
cat /data/adb/concord-root/secret
C=/data/adb/modules/concord_root/ctl.sh
sh $C status
sh $C check
sh $C restart
sh $C mode tun
sh $C mode tproxy
sh $C mode redir
sh $C mode mixed
sh $C stop
sh $C start
```
stop 只停止本次运行。永久关闭请在管理器停用模块并重启。模式持久化；不要在 Zashboard 直接切 TUN 或改监听端口。Zashboard 的 Rule/Global/Direct 是路由策略，和接管模式不同。

## 配置与订阅

修改 /data/adb/concord-root/profile.yaml，不要编辑自动生成的 candidate.yaml 或 home/config.yaml。使用可信来源，核心以 root 运行。
直接编辑 proxies 和 PROXY 组，或取消 proxy-providers 到 interval 的注释以及 use 行的注释，换成自己的 Clash 订阅 URL。保留缩进。运行 check、restart；在面板 PROXY 组选择节点，默认首项 DIRECT。
只合并订阅的节点、代理组、规则等，勿覆盖模块管理的监听端口、控制器、secret、external-ui、tun 等字段。provider 缓存相对 home 目录。默认 DNS 使用 223.5.5.5 与 119.29.29.29（明文，可改）。

## 模式与边界

- tun：独占新建 ccord0，MTU 1500，IPv4 + IPv6 规则优先级 8843，表 20883，接管主用户 UID 10000–99999 的公网流量。跳过常见内网、回环及组播地址。不会捕获系统 UID、其他用户或热点转发；Android 系统解析器、私有 DNS 和内网 DNS 可能旁路，不能视作全局防泄漏。
- tproxy：仅主用户 UID 10000–99999 的公网 TCP/UDP，IPv4 127.0.0.1:7893，IPv6 [::1]:7894。要求双栈内核 TPROXY、owner、addrtype、MARK、策略路由和透明监听权限。保留 mark 位 0x40000000、路由表 20884、优先级 8844、mangle 链 CCORD_OUT/CCORD_IN；与其他模块冲突时不要启用。绕开常见内网、回环及系统 UID，非强制 DNS 劫持。不接管热点。切换失败时尝试恢复原模式。
- redir：iptables NAT OUTPUT 仅上述应用 IPv4 TCP 公网流量，端口 7892；IPv6、UDP 等不接管。
- mixed：不改路由，应用手动设置 HTTP 或 SOCKS5 到 127.0.0.1:7890。此端口所有模式均可用，未设置口令，本机其他应用也能使用。
- 不是 eBPF；缺少 /dev/tun、系统 ip uidrange 或 IPv6、权限不足、端口被占用等情况会导致启动失败。不自动放宽安全策略。

## 排错和回退

在 /data/adb/concord-root/ 检查 boot.log、check.log、core.log。TUN 下确认 ip link show ccord0、ip -4 rule 和 ip -6 rule；选择代理节点后验证实际出口、UDP、切网与停机恢复。
出错时先 sh $C stop，再 sh $C mode mixed。若不能恢复，请禁用模块重启，确保不与其他代理同时启用。监视脚本检查进程退出，不承诺处理所有 Root 环境的强杀。
卸载保留 /data/adb/concord-root/（包含密钥、配置及缓存）；确认不需要后自行删除。安装更新保留已有配置。

## 版本及来源

Concord v0.1.1+3 (fcd534e14290150415c52bff02509ad330499105) + root-tun.patch，GPL-3.0，见随附许可证及声明。
https://github.com/concord-net/concord/tree/fcd534e14290150415c52bff02509ad330499105
构建及补丁：https://github.com/fallenleave0620/concord/tree/root-tun-v0113
Zashboard v3.30.0，MIT，来自 https://github.com/Zephyruso/zashboard/releases/download/v3.30.0/dist.zip 。

## 在线升级

首次从本地安装 v0.2.0 后，管理器通过 module.prop 指定的 updateJson 查询新包，仅在远程 versionCode 更高时提示。下载后由用户确认安装并重启。老包没有更新入口，需手动升级一次。
## 分应用代理

在 KernelSU 模块 WebUI 中切换「全部」「黑名单」（选中绕过）或「白名单」（只接管选中项），按包名或 UID 搜索后勾选，点保存。未保存的修改在刷新、切换模式或重启时放弃。
TUN、TProxy、Redir 共用一份名单，Redir 只处理 IPv4 TCP。Mixed 不做自动接管，不显示也不执行名单；手动指定的代理不受限制。
主用户 UID 10000–99999；共享 UID 的应用一起生效。名单写入 /data/adb/concord-root/apps。安装、卸载或重装应用后重启核心以更新 UID。白名单没有有效应用时拒绝应用，启动时也不会扩大接管范围。
运行中保存将短暂断开并重启，失败尝试恢复；停止时仅保存。

## TProxy → 绕过

底栏切换页面；应用页在 Mixed 隐藏，绕过页只对 TProxy 开放。两个开关默认关闭。根据实际目的 IP 在打标前匹配，不按域名判断，Fake-IP 不一定匹配。绕过优先于 Concord 内部的代理/拒绝规则。
数据来自 [gaoyifan/china-operator-ip](https://github.com/gaoyifan/china-operator-ip/tree/ip-lists) 的 china.txt / china6.txt。内置快照可离线使用，手动更新通过 HTTPS curl 同时拉取两份，校验地址和条目数后切换，失败保留旧规则。手动更新的快照优先于包内数据。
需要相应的 iptables-restore、ip6tables-restore 支持 -n 和 goto；不依赖 ipset。保存开关或更新已启用的规则会重启运行中的服务；停止时保存供下次启动。
命令：`sh /data/adb/modules/concord_root/ctl.sh cn-info` 查看开关、条数与 UTC 获取时间。`cn-set 10` 仅 IPv4，`01` 仅 IPv6，`11` 全开，`00` 全关；`cn-update` 更新双栈数据。

## 订阅与 DNS

KernelSU → 订阅 → 添加订阅。只接受可信 HTTPS 完整 YAML（最大 4 MiB，最多 20 份），需要 curl。保存后点启用；未运行时下次启动生效。更新按钮重新下载，全部更新逐份执行，不设置定时器。编辑时地址留空保留原链接。删除前切换其他配置。选择本地配置恢复原 profile.yaml。
原文、链接和覆写保存在 Root 私有目录的 subs.json，未加密，请勿分享配置、日志和截图。模块使用独立助手 subctl 处理 YAML；原始配置不会作为命令执行。仅导入节点、策略组、规则、提供者、hosts、sniffer、DNS 等业务字段。端口、面板、密钥和 TUN 由模块控制，远程脚本、监听和外部 UI 不导入。仅支持 HTTPS 或 inline 提供者，缓存路径由模块分配。订阅仍会决定流量及解析去向，不是安全沙箱。
DNS 覆写默认关闭，保留原字段（监听固定 127.0.0.1:1053），无 DNS 时默认 redir-host + 223.5.5.5 / 119.29.29.29。开启会启用 DNS，留空的字段沿用订阅。取消保留会移除对应策略。respect-rules 要求节点 DNS；不合法配置会拒绝应用。不会修改 Android 私人 DNS。Fake-IP 可能无法匹配真实 IP 绕过规则。
打包另需 Go 1.27.5 和锁定的 gopkg.in/yaml.v3。
