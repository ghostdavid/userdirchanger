# 当前结构

## 组件
- `UserDirChanger.ps1`：版本 `4.0.1`，提供 `Migrate`、`Restore`、`Status` 三种操作，也是目标目录中独立还原工具的来源。
- `Build.ps1`：读取入口版本、校验构建工具并生成对应版本包；成功后删除其他版本目录。交付 EXE 内嵌 `requireAdministrator` 清单。
- `tools/ps2exe/`：随项目保存的 PS2EXE `1.0.18` 便携构建工具、来源校验记录和许可证，不做全局安装。
- `userdirchanger-v4.0.1/`：纳入 Git 的唯一交付版本目录，仅包含 `UserDirChanger.exe` 和 `PS2EXE.LICENSE`；项目根目录不保留 EXE，旧版本目录由构建脚本清理。
- `testdata/`：只读参考基线，包含两个 AutoIt 程序、原始部署配置、26 值注册表样本和两个防删除标记，不参与脚本运行。
- Windows 系统组件：`.NET Registry.CurrentUser` 通过显式可写句柄更新和恢复用户文件夹路径，`reg.exe` 导出完整注册表项，`regedit.exe /S` 导入，`robocopy.exe` 复制目录；PowerShell 终端负责确认、状态、执行过程、错误和结果输出，不依赖图形界面组件。

## 迁移数据流
```text
参考默认源目录 %SystemDrive%\Users\%USERNAME%
        ↓
校验固定磁盘、目录重叠及源路径；已有目标目录允许非空
        ↓
终端显示变更说明，仅 Y/Yes（不区分大小写）/是 继续（其他输入取消，无超时） / WhatIf → 权限测试 → 创建恢复脚本和防删除标记
        ↓
导出完整 User Shell Folders，已有备份另存时间戳副本
        ↓
快照原注册表 → 写入六类迁移目录的 11 个 REG_EXPAND_SZ 值，不修改收藏夹
        ↓
建立逐项合并记录，同名目标项保存到独立冲突备份
        ↓
Robocopy /IS 合并六类目录，/XJ 避免联接点循环；终端显示完整文件、目录、进度与汇总日志
        ↓
全部复制成功后，源目录逐一重命名为同卷回滚副本
        ↓
全部改名成功后删除回滚副本；失败则按记录恢复源目录、目标和注册表（包括尚无合并状态的首步失败），终端区分原始原因与回滚结果
        ↓
默认重启 Explorer，终端显示完成结果及冲突备份位置
```

默认迁移目标为 `D:\UserData` 下的 Desktop、Documents、Downloads、Music、Pictures、Videos，不包含 Favorites。收藏夹不复制、不合并、不更新注册表路径，也不删除源目录；Status、Restore 目录创建和迁移快照均不包含收藏夹。目标根目录根据运行入口生成 `UserDirChanger还原工具.ps1` 或 `UserDirChanger还原工具.exe`，同时生成注册表备份和两个参考防删除标记。六类目标均允许已有内容，目标独有文件保持原位；同名项的正常目标路径使用源版本，原目标版本保存到 `UserDirChanger_合并冲突备份`，文件与目录同名时也保留双方。已有冲突备份不会覆盖，没有冲突时不保留空目录。回滚按逐项记录移除本次新增项并恢复原目标项，不再清空整个已有目录。

## 还原数据流
```text
还原工具优先从自身目录定位备份；主脚本支持显式路径和目标目录
        ↓
终端显示变更说明，仅 Y/Yes（不区分大小写）/是 继续（其他输入取消，无超时） / WhatIf → 停止 Explorer
        ↓
在 %SystemDrive%\Users\%USERNAME% 创建六类默认目录
        ↓
regedit /S 导入完整备份 → 重启 Explorer → 关闭参考窗口
        ↓
提示用户手动搬回文件；目标目录中的还原工具副本延时自删除
```

还原不自动移动用户文件。`Status` 始终从当前注册表读取实际路径，不受迁移源目录默认值影响。

## 构建数据流
```text
Build.ps1 读取 UserDirChanger.ps1 的三段式版本
        ↓
校验 tools/ps2exe/SOURCE.json、模块版本和编译器 SHA-256
        ↓
从项目内导入 PS2EXE 1.0.18，不访问全局模块
        ↓
生成 userdirchanger-v<版本>/UserDirChanger.exe
（文件版本 <版本>.0，内嵌 requireAdministrator 清单）
        ↓
版本包收集 PS2EXE.LICENSE
        ↓
校验成功后删除其他三段式版本目录；最新版本目录纳入 Git
```

打包保留 Windows 控制台默认编码，不启用 PS2EXE `-UNICODEEncoding`，确保经 PowerShell 管道捕获的 `reg.exe` 和 Robocopy 日志按原生程序的实际编码解码。

打包入口同时兼容 `$ScriptRoot` 与 `$PSScriptRoot`。EXE 迁移生成独立还原 EXE，脚本迁移生成独立还原脚本。所有确认、状态、执行过程、错误和结果均在终端显示；打包版在交互运行结束时等待 Enter，显式 `-Force` 或输入重定向不等待，失败退出码为 1。

## 已确认安全差异
- 不用内嵌 7-Zip 或压缩包，直接生成等价目录、独立还原工具和标记。
- 不覆盖已有注册表备份；冲突时使用时间戳文件名。
- 采用复制后删源和回滚副本，不照搬参考程序无错误检查的直接递归删除。
- 支持显式源、恢复和目标路径，但默认路径与参考程序一致。
- 可用 `-NoExplorerRestart` 明确关闭默认 Explorer 重启；默认行为与参考程序一致。
