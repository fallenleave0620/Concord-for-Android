# Concord for Android · 维护与发布

模块只在 `magisk-module` 分支维护。`main` 的上游稳定版 CLI 构建是另一条流水线。设备数据、签名凭据、构建缓存不进入仓库。

## 先辨认版本

- [release.json](release.json) 描述待构建版本；[update.json](update.json) 是 KernelSU 当前可见版本。两者不同表示尚未切换，不能直接复制后推送。
- 展示名可改；`concord_root`、`/data/adb/concord-root/`、`Concord-Root-X.Y.Z-arm64.zip`、`module-vX.Y.Z` 和原始 Raw 地址保持不变。
- [generation.go](tools/subctl/generation.go) 的 `generation` 只在确认配置不兼容时递增。当前为 1。同代保留设置，跨代在安装时记录请求，重启后隔离并重建。隔离存档不是 WebUI 可直接恢复的同代备份。

## 改动入口

| 任务 | 文件和约束 |
| --- | --- |
| 安装及启动 | `module/customize.sh` → `module/service.sh` → `module/ctl.sh`。脚本拆分在 `concord/scripts/`，新增脚本要同步加载、打包及升级预检。 |
| 配置 | `tools/subctl/layout.go` 管持久设置和快照；`state.go` 校验；`generation.go` 管代次；`backup.go` 管同代备份。勿直接改运行快照。 |
| 分流 | `concord/defaults/config.yaml` 与 `tools/subctl/defaults.go` 必须逐字节一致。模板变化需检查 `main.go` 原厂模板判定，不能覆盖用户手改内容。 |
| 订阅与调优 | `aggregate.go`、`merge.go`、`usage.go` 和 `tuning.go`。不记录订阅 URL、密钥或原始日志。 |
| 管理页 | `webui/` 通过受限控制命令调用模块，`tools/app-labels/` 解析应用；不要把有 Root 权限的管理页和代理面板合并。 |
| 打包 | `tools/release_core.py` 固定本仓库 Android arm64 正式版 TAG 和 SHA256；下载与 `build.py` 打包共用 verify_core，不再从旧模块 ZIP 提取。升级核心需同时复核上游源码、补丁、摘要、许可及 TUN 真机行为。 |

## 独立核心与模块的发布边界

- 默认分支 `magisk-module` 每 6 小时或手动调用 `main` 的 [Android arm64 工作流](https://github.com/fallenleave0620/Concord-for-Android/blob/main/.github/workflows/concord-arm64.yml) 跟踪上游正式版，应用 Root TUN 补丁并检查产物标记。补丁不适用时应修复补丁，不能跳过检查。普通 CLI 默认不启用 Root TUN。
- WebUI 读取本仓库 Latest 中的 `concord-android-arm64`，不是上游二进制。`v0.1.1+3` 的补丁重编标签为 `android-arm64-v0.1.1+3-root-tun.1`，不能用旧的同基线标签代替。模块仍发布为 Pre-release，不抢占 Latest；更新 Latest 不会替换模块 ZIP 内固定的核心。
- [下载校验](tools/subctl/core.go)负责复查标签、摘要、大小和 ELF；[槽位管理](concord/scripts/core.sh)负责检查补丁标记、按当前模式预检并切换。`cores/active` 首行记录槽位、标签和可选的 `tun` 标记，次行仅用于首次启动回退。[服务脚本](concord/scripts/service.sh)确认就绪后保留首行。不要手改槽位记录。

## 发布前检查

从仓库根运行，使用可信本地工具链及已就绪的依赖。测试使用临时目录，不要在手机运行这些模拟脚本。

```sh
(cd tools/subctl && go test -count=1 ./... && go vet ./...)
node --check webui/control.js
python3 -B tests/publish.py
for t in tests/*.sh; do sh "$t" || exit 1; done
git diff --check
```

## 从候选到在线更新

1. 同步 `release.json` 的版本、严格递增的 versionCode 和下载地址，以及 `module/module.prop`、WebUI 关于页和页脚、模块使用说明。`CHANGELOG.md` 首段以新版本一级标题开头，写明升级影响。不要手改 `update.json`。
2. 普通代码推送只构建，部分纯文档或清单改动会跳过。确认发布后，推送的最后一条提交标题必须恰为 `release: module-vX.Y.Z`，与候选一致。仅限原仓库模块分支；避免将版本改动先单独推送再推空提交。
3. [Actions](.github/workflows/module.yml) 的 build 任务只读，运行测试、复用已验证核心、编译助手并上传产物。publish 任务串行，仅它使用 `actions: read` 和 `contents: write`，使用临时 `GITHUB_TOKEN`，不需要个人令牌。
4. [发布工具](tools/publish.py) 校验提交、版本、ZIP 摘要、模块信息及权限；创建草稿、上传并核验 GitHub 摘要，标记为 Pre-release 而非 Latest。匿名回下载逐字节一致后，仅提交 `update.json`，普通快进推送。随后等待无参数 Raw 地址返回新内容。
5. 确认两个提交、Release 附件、Raw 清单、CLI Latest；本机交接文档更新版本、摘要、测试范围与真机状态。

### 发布后如何核对版本

对照 Release 的模块 ZIP、机器人提交中的 `update.json` 和管理器使用的默认 Raw 地址，核对 `version`、`versionCode` 与 `zipUrl`。若分支地址仍返回旧版，用机器人提交的完整 SHA 替换 Raw URL 中的 `magisk-module` 复核。固定提交正确而默认地址滞后时，等待缓存刷新，不要重复发布。同步首页下载链接时使用普通文档提交。

## 失败处理

- 构建或公开附件验证失败：不会切换清单。查看失败步骤，检查上游资源和版本字段。不要覆盖同名已发布包。
- 仅 publish 任务失败且分支未变：优先重跑失败任务，复用原构建产物。草稿或已公开附件必须匹配原提交及摘要；全量重跑可能因在线资源变化而产生不同字节。
- 已有更新提交或远端分支前进：任务拒绝旧提交；禁止强推。若清单已推送，仅 Raw 回验超时，先检查缓存和实际内容，不要重复发版。
- 写权限或分支保护拒绝：保留原清单，不绕过策略。若要回退，使用更高版本码发布修复包。
