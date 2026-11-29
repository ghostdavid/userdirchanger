# 项目指令

## 入口与事实来源
- 功能源码只有 `UserDirChanger.ps1`；当前结构和数据流以 `ARCHITECTURE.md` 为准。
- `Build.ps1` 是唯一打包入口，使用 `tools/ps2exe/` 中随项目保存的 PS2EXE `1.0.18`，每次生成对应 `userdirchanger-v<版本>` 包，成功后删除其他版本目录；版本目录纳入 Git，只保留最新版本，不在项目根目录复制 EXE，不得改为全局安装模块。交付 EXE 请求 UAC 管理员权限，所有交互、状态和错误均输出到终端。
- 迁移与还原的设计变更须核对 `docs/decisions/001-powershell-reimplementation-safety.md`。
- `testdata/` 保存原始参考程序、部署配置、注册表样本和防删除标记，是行为核对基线，不是 PowerShell 的运行时依赖。
- 当前版本为 `4.0.1`，提供手动迁移（不含收藏夹）、还原和 Status；按用户确认移除了首次登录部署及 `Config.ini`，已确认的安全差异必须保留在决策记录中。

## 运行与安全
- 优先使用 PowerShell 7.7 或更高版本，同时保持 Windows PowerShell 5.1 兼容；运行时不引入第三方 PowerShell 模块，构建工具仅限已确认的便携 PS2EXE。
- 未经用户明确授权，不运行参考 EXE、不导入样本注册表、不在当前用户环境执行真实迁移或还原。
- 预检使用 `-WhatIf`；文件系统验证只使用 `.sandbox/`，注册表和 Explorer 使用隔离模拟。
- 不覆盖或删除已有注册表备份及 `testdata/` 中的防删除标记。
- 实际迁移和还原需要管理员权限；Status 与 WhatIf 保持只读。
- 默认交互必须先在终端说明可能变更，无超时等待用户输入 `Y`、`Yes`（不区分大小写）或 `是`；其他输入或直接 Enter 取消，仅用户显式 `-Force` 可跳过确认。

## 维护
- 行为变化时同步更新 `ARCHITECTURE.md` 和 `README.md`；设计原因变化时更新对应决策记录。
- 运行时使用 Windows 自带的 `reg.exe`、`regedit.exe`、`robocopy.exe` 和 PowerShell 终端输入输出，无第三方运行时依赖、图形界面依赖、锁文件或测试框架。
- 构建使用已确认的便携 PS2EXE `1.0.18`；`tools/ps2exe/SOURCE.json` 记录来源和编译器 SHA-256，修改工具版本时必须同步记录并重新验证打包产物。不得启用 `-UNICODEEncoding`，避免原生程序日志被按 UTF-16 错误解码。
