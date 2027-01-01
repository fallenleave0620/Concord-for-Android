# Concord for Android

Concord for Android（原 Concord Root）是为已 Root 的 Android arm64 设备设计的分应用代理模块，支持 KernelSU 和 Magisk。模块使用 Rust 编写的 Concord 代理核心，由社区独立维护，与上游客户端和命令行程序分开发版。

在 KernelSU 管理页导入多份 Clash / Mihomo 订阅，选择哪些应用走代理。模块按地区合并节点，Smart 策略组根据测速和实际连接表现选路；你也可以在内置的 Zashboard 中手动切换策略。

## 日常使用

- **更新订阅**：选择「全部更新」后，模块统一校验并应用。失败时保留原订阅，成功时运行中的核心通常只重启一次。
- **切换网络**：TUN / TProxy 共享系统 DNS 时，切换 Wi-Fi 和移动数据后会自动复核 IPv6 明文 DNS 回退规则，无需为此重启核心。
- **运行时配置**：在「更多」按字段查看脱敏启动 YAML，搜索可定位原行号，不会修改配置。
- **异常恢复**：默认开启。守护进程仍在运行时，核心意外退出或 TUN 网卡持续消失会触发恢复，5 分钟内最多尝试两次。主动停服或暂停接管不会触发恢复。
- **排查连接**：「概览」区分 DNS 来源和本次启动模式。「更多 → 接管自检」可离线检查进程、端口、路由和 DNS 规则，不测试节点或外网连通性。

## 接管方式

- **TUN（默认）**：接管 TCP 和 UDP，使用 GeoSite 与 GeoIP 分流。
- **TProxy**：可让中国大陆 IP 提前直连，优先使用 ipset，不可用时回退到 iptables 分桶。
- **Redir / Mixed**：前者只接管 IPv4 TCP，后者仅提供本机 HTTP / SOCKS5 代理端口。

[KernelSU 更新清单](update.json) · [维护与发版指南](MAINTENANCE.md) · [构建记录](https://github.com/fallenleave0620/Concord-for-Android/actions/workflows/module.yml)

[下载 v1.1.1 预发布版（arm64）](https://github.com/fallenleave0620/Concord-for-Android/releases/tag/module-v1.1.1) · [安装、配置和排障](module/README.md) · [更新记录](CHANGELOG.md) · [全部版本](https://github.com/fallenleave0620/Concord-for-Android/releases)

v1.1.1 去除了管理页按钮、底部导航和折叠标题点按时的蓝色方框，保留按压反馈和键盘焦点提示。若 KernelSU 暂未显示新版，可从上方预发布页下载模块 ZIP 覆盖安装。

**从 v0.x 升级必须重启一次，旧配置不再自动导入。** 首次重启会把旧配置、订阅、名单、规则和缓存隔离到 `/data/adb/concord-root/backups/reset-*/previous/`，保留已有备份与独立日志。新配置默认 TUN，重新生成面板密钥，请重新添加订阅。安装前请另行备份；旧存档含敏感信息，不要分享或整目录回填。仅跨配置代次重置，同代小更新保留设置。

`/data/adb/concord-root/` 下，`settings.yaml` 管接管模式和应用名单，`config.yaml` 管无订阅时的 Clash 分流。请勿分享包含密钥、节点或订阅的文件。

## 更新模块还是更新核心？

- **更新管理页、脚本或内置核心**：在 KernelSU 中检查模块更新，或从本仓库的 `module-v…` 预发布下载模块 ZIP，原地覆盖安装。不要把 GitHub Latest 中的命令行程序当作模块刷入。
- **只更新代理核心**：在「更多 → Concord 核心」检查本仓库自行编译的 [Android arm64 正式版](https://github.com/fallenleave0620/Concord-for-Android/releases/latest)。检查时可以保持运行；安装或恢复内置核心前必须停止服务，暂停接管不算停服。

TUN、TProxy、Redir 和 Mixed 均支持带 Root TUN 补丁的更新核心。已有独立核心会在同代模块升级后保留。详见[更新与回退](module/README.md#更新-concord-代理核心)。

## 源码导航

| 目录 | 用途 |
| --- | --- |
| [module](module/) | 管理器安装、开机、控制、卸载入口和手机端说明 |
| [concord/scripts](concord/scripts/) · [defaults](concord/defaults/) | 按功能拆分的控制逻辑、默认 Clash 模板 |
| [webui](webui/) | 管理页 HTML、CSS、JS，打包为 `webroot/` |
| [tools](tools/) | Go 配置助手、应用标签助手、核心补丁与 Release 校验 |
| [tests](tests/) | 隔离的安装、升级、服务、订阅和网络模拟 |
| [build.py](build.py) | 按允许清单组装 ZIP；`release.json` 为候选版本，公开验证后才更新 `update.json` |

## Contributors

| <img src="https://avatars.githubusercontent.com/u/61518101?s=144" alt="fallenleave0620" width="72"> | <img src="https://avatars.githubusercontent.com/in/1144995?s=144" alt="ChatGPT Codex Connector" width="72"> | <img src="https://avatars.githubusercontent.com/in/956858?s=144" alt="Gemini Code Assist" width="72"> |
| :---: | :---: | :---: |
| [**fallenleave0620**](https://github.com/fallenleave0620) | [**ChatGPT**](https://chatgpt.com/) | [**Gemini**](https://gemini.google.com/) |
| 项目维护与真机验证 | AI 辅助开发、测试与文档 | AI 辅助开发、测试与文档 |

参与开发前请阅读 [项目协作约束](AGENT.md) 与 [维护手册](MAINTENANCE.md)。

## 构建和开源许可

[模块工作流](.github/workflows/module.yml) 直接打包与管理页更新同源的 [Android arm64 正式版](https://github.com/fallenleave0620/Concord-for-Android/releases/tag/android-arm64-v0.1.1+3-root-tun.1)，校验固定 SHA-256、架构与 Root TUN 标记。若最新正式版与内置核心相同，无需重复下载；已装其他版本可停服后恢复内置。构建与发布分开，校验公开下载后再更新 KernelSU 清单。

| 组件与对应源码 | 许可及说明 |
| --- | --- |
| [Concord v0.1.1+3](https://github.com/concord-net/concord/tree/fcd534e14290150415c52bff02509ad330499105) + [Root TUN 补丁](tools/patches/root-tun.patch) | [GPL-3.0-or-later](module/licenses/Concord-LICENSE)，修改为可选的 Root 自建 TUN；含 [第三方声明](module/licenses/Concord-THIRD_PARTY_NOTICES.md)，包括 Max Lv 的 meow-rs（MIT） |
| [Zashboard](https://github.com/Zephyruso/zashboard) | MIT，官方正式版完整 dist.zip，版本及摘要见 ZIP 内 META-INF/Zashboard.source |
| [Go](https://go.dev/LICENSE) / [go-yaml v3.0.1](https://github.com/go-yaml/yaml/tree/v3.0.1) | BSD-3-Clause / MIT 及 Apache-2.0，保留 NOTICE |
| [MetaCubeX/meta-rules-dat](https://github.com/MetaCubeX/meta-rules-dat) / [china-operator-ip](https://github.com/gaoyifan/china-operator-ip) | GeoSite、GeoIP 及 CN 双栈网段，数据归各上游作者所有，适用各自的许可与来源声明。 |

分发包保留 `META-INF/licenses/` 中的许可文本与声明。安装时排除 `META-INF/`，这些文件不进入手机模块目录。核心对应源码由上表固定提交、补丁及[原始构建脚本](https://github.com/fallenleave0620/Concord-for-Android/tree/bd82677f/.github)组成。
