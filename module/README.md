# Concord Root 0.7.1 · Android arm64 测试版

自用目标：一加 Ace 3V / android14-6.1 / Magisk 或 KernelSU。未在手机上实测。
先停用 NetProxy、其他透明代理、自启服务和 VPN，再在管理器中从本地安装 ZIP，首次安装需重启。无需刷入 recovery。模块不更改 SELinux，也不下载可执行文件。

## 启动与面板

修复应用列表、CN 状态查询误入命令帮助分支。启动时将核心与监控进程从管理器应用 cgroup 分离，避免一并冻结或回收；若系统拒绝分离，请通过开机服务启动。连续三次未检测到 TUN 才回收。异常消失后升级会核实旧 PID、网卡和进程状态，避免误清理。未修改系统安全策略。 服务启动和异常回收记录见 `/data/adb/concord-root/boot.log`。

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
没有远程订阅时，直接编辑 proxies 和 Proxy 组，或取消 proxy-providers 到 interval 的注释以及 use 行的注释，换成自己的 Clash 订阅 URL。保留缩进。运行 check、restart；在面板 Proxy 组选择节点，默认首项 DIRECT。
只合并订阅的节点、代理组、规则等，勿覆盖模块管理的监听端口、控制器、secret、external-ui、tun 等字段。provider 缓存相对 home 目录。默认使用 DoH。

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

## 模块热升级

从 v0.5.0 及以上相同 ID、非降级、已启用模块升级时，若管理器提供标准且独立的 modules_update 暂存路径，会预检、备份并替换模块运行文件。原本运行的核心短暂停启，断开已有连接；原本停止则保持停止。配置与订阅目录不替换。失败尝试还原原文件与服务。
安装输出 Updated live 后关闭再打开 WebUI。管理器可能仍显示待重启，模块不会伪造已完成的管理器状态。首次安装、旧版不兼容、非标准路径、权限不足或预检失败时查看 /data/adb/concord-root/upgrade.log 与 check.log；配置有误应修复后再重试。

## 订阅聚合和 DNS

只导入可信的完整 HTTPS Clash YAML（每份 4 MiB，最多 20 份，聚合后小于 16 MiB），需 curl。保存、编辑、更新、删除均重新生成配置，运行中会重启服务。全部更新依次进行。单份失败不会提交该次变更。删除最后一份后恢复本地 profile.yaml。
所有已存订阅自动合并，包括旧版不在使用的订阅。只使用节点、代理提供者和 DNS 相关信息（含 hosts、规则提供者），不沿用机场的规则与分组。默认分流顺序见下文；已有 TProxy CN 绕过和应用分流更先执行。原始链接、覆写和 YAML 在 Root 私有 subs.json 中明文保存，勿分享。
在 Zashboard 选择 Proxy 下的地区或 DIRECT。按节点名称、旗帜和常见代码归入香港、台湾、日本、美国、新加坡或其他地区；不按 IP 定位。地区用 smart，可在面板固定一个节点。静态空地区省略；动态提供者加载前无法确定是否为空，空组使用 REJECT 而非直连。不能解析的节点仍受 Concord 自身限制。
每份订阅独立保存 DNS 覆写，默认关闭。主来源决定全局 DNS、Fake-IP 模式、冲突项；原活动订阅优先，否则最早保存的优先。合并有序域名策略、hosts 和相同列表模式的 Fake-IP 过滤（rule 模式只保留主来源）。可见节点域名按来源使用 proxy-server-nameserver 或 nameserver；已命中的优先策略优先。同一域名无法按节点区分。运行期间动态获取的 provider 节点无法预知域名，使用合并后的策略和全局回退。
监听固定 127.0.0.1:1053。无 DNS 段时采用模块默认。引用原机场组的 dialer-proxy 等特殊链式配置可能无法聚合，需调整。不会修改系统私人 DNS。
打包另需 Go 1.27.5 和锁定的 gopkg.in/yaml.v3。

## 默认分流与 DNS

参考 [Mihomo 配置](https://github.com/MetaCubeX/mihomo/blob/Meta/docs/config.yaml)。LAN 和本地域名优先直连，.cn 和 cc-cn 直连，cc-global 走 Proxy，已有目标 IP 命中中国大陆 IPv4/IPv6 时直连，其他走 Proxy。无订阅时 Proxy 仅含 DIRECT。TProxy 的 CN 绕过发生更早，需要域名优先时请关闭绕过。
[MetaCubeX 域名规则](https://github.com/MetaCubeX/meta-rules-dat/tree/meta/geo/geosite) cn.list、geolocation-!cn.list 随安装包更新；IP 规则复用 CN 快照，在服务启动时读取。不额外下载 GeoIP/GeoSite。保留规则名 cc-cn、cc-global、cc-v4、cc-v6。
默认国内、引导与节点解析用国内 DoH，其他查询通过 Proxy 走 Cloudflare/Google DoH。机场已有 DNS、手动覆写和自定义本地配置仍优先，不改变 Android 系统 DNS。
聚合时按原始节点名忽略 (?i)(剩余|到期|到期 间|官网|ExpireAt|流量|重置|订阅|Traffic|Expire|Website)；Provider 保留原排除条件。若订阅合并后不再有可用节点或提供者则拒绝应用。
分应用列表可筛选系统或用户应用；分类不是代理策略，主用户 UID 10000–99999 之外不可选。
