# Concord Root · Android arm64

Magisk / KernelSU 代理模块，支持 TUN、TProxy、Redir、Mixed、分应用代理和多订阅聚合。与普通 Android CLI 分开发版。

[安装、配置和排障](module/README.md) · [更新记录](CHANGELOG.md) · [预发布](https://github.com/fallenleave0620/concord/releases/tag/module-v0.9.0)

从 v0.8.0 及更早版本升级需要重启一次。只编辑 `/data/adb/concord-root/config.yaml`，不要上传含密钥或订阅的配置。

## 构建和开源许可

[模块工作流](.github/workflows/module.yml) 复用 [v0.8.0 Release](https://github.com/fallenleave0620/concord/releases/tag/module-v0.8.0) 的 Root TUN 核心，校验 ZIP 与核心 SHA-256 后只编译 Go 配置助手和应用标签 DEX。构建与发布分开，校验公开下载后再更新 KernelSU 清单。

| 组件与对应源码 | 许可及说明 |
| --- | --- |
| [Concord v0.1.1+3](https://github.com/concord-net/concord/tree/fcd534e14290150415c52bff02509ad330499105) + [Root TUN 补丁](module/root-tun.patch) | [GPL-3.0-or-later](module/licenses/Concord-LICENSE)，修改为可选的 Root 自建 TUN；含 [第三方声明](module/licenses/Concord-THIRD_PARTY_NOTICES.md)，包括 Max Lv 的 meow-rs（MIT） |
| [Zashboard](https://github.com/Zephyruso/zashboard) | MIT，官方正式版完整 dist.zip，版本及摘要见 ZIP 内 META-INF/Zashboard.source |
| [Go](https://go.dev/LICENSE) / [go-yaml v3.0.1](https://github.com/go-yaml/yaml/tree/v3.0.1) | BSD-3-Clause / MIT 及 Apache-2.0，保留 NOTICE |
| [MetaCubeX/meta-rules-dat](https://github.com/MetaCubeX/meta-rules-dat) / [china-operator-ip](https://github.com/gaoyifan/china-operator-ip) | GeoSite、GeoIP 及 CN 双栈网段，数据归各上游作者所有，适用各自的许可与来源声明。 |

分发包保留 `META-INF/licenses/` 中的许可文本与声明。安装时排除 `META-INF/`，这些文件不进入手机模块目录。核心对应源码由上表固定提交、补丁及[原始构建脚本](https://github.com/fallenleave0620/concord/tree/bd82677f/.github)组成。
