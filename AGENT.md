# Concord for Android · 项目协作约束

本文件适用于 `magisk-module` 分支。先读 [项目说明](README.md)、[使用说明](module/README.md) 和 [维护手册](MAINTENANCE.md)。如果说明与当前代码不一致，先核实分支、版本和实际行为。

## 工作范围

- 默认分支 `magisk-module` 负责 Android arm64 模块、管理页、配置助手及模块发布。`main` 负责 Rust 核心及其构建；不要把两个工作树互相覆盖。
- 开始前核对分支、远端和未提交改动；只暂存本次涉及的路径。不要提交构建缓存、安装包、设备快照、日志、环境文件或凭据。
- 新增 Shell 脚本时同时检查 `module/ctl.sh` 的加载、`build.py` 的打包清单和热升级预检。管理页在 `webui/`，配置生成和脱敏在 `tools/subctl/`。

## 运行与数据安全

- 稳定模块 ID 为 `concord_root`。程序目录随更新替换；用户数据保存在 `/data/adb/concord-root/`。配置代次由 `generation.go` 定义，不按版本号猜测。不得绕过锁、修订检查、备份和回退机制。
- 区分持久设置、本次启动配置和实时状态。运行配置只读、按需脱敏展示，禁止向页面、日志或测试夹具写入真实密钥、订阅链接、节点凭据或原始配置。
- Root 管理页与 Zashboard 隔离。应用 UID 查询失败时停止接管，不得扩大代理范围。不要通过关闭 SELinux 或放宽权限来修复 Binder 问题。
- 保持 TUN、TProxy、Redir、Mixed 的功能边界。修改网络逻辑时验证暂停、恢复、停止清理及失败回滚；不能把端口就绪当作外网可用。
- 热升级需等待安装器结束及管理器写入更新标记。保留原运行状态、预检与失败恢复路径；不要在安装器尚未退出时覆盖正式目录。

## 验证与交付

- 按 [发布前检查](MAINTENANCE.md#发布前检查) 执行相关离线测试。修复缺陷时补充回归用例；分别记录离线、CI 和真机结果。真机安装、重启、联网测试及发布需事先取得授权。
- 模块内置核心和独立更新使用本仓库的 Android arm64 正式版，核对 SHA-256、架构和 Root TUN 标记。保留上游许可与第三方声明。
- `release.json` 是候选清单，`update.json` 是在线清单。正常发版由工作流验证公开附件后更新在线清单。模块使用预发布，不占用核心 Latest。
- 普通提交不得使用 `release: module-vX.Y.Z` 标题。仅在明确要求跳过工作流的文档提交中使用 `[skip ci]`，不要修改 CI 权限来跳过检查。
- 提交前检查差异和敏感信息。使用真实提交者的 GitHub 关联邮箱或个人 noreply 邮箱，仅在本仓库配置。
- 按实际参与情况填写 `Co-authored-by`，不使用占位邮箱或冒用官方 Bot 身份。ChatGPT、Gemini 等 AI 工具的辅助贡献在 [Contributors](README.md#contributors) 中说明，图标不代表官方参与。
