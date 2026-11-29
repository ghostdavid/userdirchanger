# UserDirChanger 4.0.1

`UserDirChanger.ps1` 是参考程序的 PowerShell 功能复刻，迁移桌面、文档、下载、音乐、图片和视频，提供完整注册表备份、还原和状态查询。收藏夹相关目录功能已移除。

## 环境要求
- Windows，以及 Windows PowerShell 5.1 或 PowerShell 7；已安装 PowerShell 7 时优先使用 `pwsh`。
- 实际迁移和还原需要管理员权限；脚本的 `Status` 和 `-WhatIf` 不需要修改系统。
- 运行时仅使用 Windows 自带组件，无需第三方模块或工具；打包工具已随项目保存。

## 从源码运行
以下命令在项目根目录执行；使用 Windows PowerShell 时，将 `pwsh` 换成 `powershell`。

### 查看状态
```powershell
pwsh -NoProfile -File .\UserDirChanger.ps1 -Action Status
```

### 预演并迁移
```powershell
pwsh -NoProfile -File .\UserDirChanger.ps1 -Action Migrate -TargetRoot 'D:\UserData' -WhatIf
pwsh -NoProfile -File .\UserDirChanger.ps1 -Action Migrate -TargetRoot 'D:\UserData'
```

默认源目录与参考程序一致：`%SystemDrive%\Users\%USERNAME%`，默认目标为 `D:\UserData`。实际修改前，终端会显示可能变更结果并持续等待输入；只有输入 `Y`、`Yes`（不区分大小写）或 `是` 才继续，其他输入或直接按 Enter 均取消。`-Force` 仅供用户主动自动化时跳过确认。

所有确认、状态、错误和执行过程均在终端显示，包括 Robocopy 文件列表、进度和汇总。打包 EXE 在交互运行结束时等待按 Enter 关闭；显式 `-Force` 或重定向输入时不等待。

迁移会：
- 备份完整 `User Shell Folders` 注册表项并写入六类迁移目录的 11 个值，不修改收藏夹。
- 合并到已有目标文件夹，保留目标独有文件，不再要求非桌面目录为空，也不再单独搬离桌面内容。
- 收藏夹相关目录功能已移除，迁移、Status、Restore 目录创建和迁移快照均不包含收藏夹。
- 同名项的正常目标路径使用源版本，原目标版本按原相对路径保存到 `UserDirChanger_合并冲突备份`；文件与目录同名时也保留双方。
- 复制全部目录成功后再移除源目录；中途失败按逐项合并记录恢复注册表、源目录和目标原有内容。
- 在目标目录生成与入口对应的独立还原脚本或还原 EXE，以及两个防删除标记。
- 默认重启 Explorer；`-NoExplorerRestart` 可关闭此行为。

可选参数：
- `-SourceProfileRoot <路径>`：显式指定六类迁移源目录的共同父目录。
- `-BackupPath <路径>`：指定注册表备份位置。
- `-Force`：明确跳过本次交互确认；正常启动不会自动添加此参数。
- `-NoExplorerRestart`：不停止或重启 Explorer。

默认备份为 `<目标根目录>\UserDirChanger_Backups.reg`。已有备份不会覆盖，会改用带时间戳的文件名。发生冲突时，完成提示会给出冲突备份的实际路径；已有冲突备份同样不会覆盖，没有冲突时不保留空目录。即使首次注册表写入失败、尚未开始目录合并，也会尝试恢复快照，并在终端分别显示原始原因和回滚结果。

### 还原
```powershell
pwsh -NoProfile -File .\UserDirChanger.ps1 -Action Restore -BackupPath 'D:\UserData\UserDirChanger_Backups.reg'
```

还原会在 `%SystemDrive%\Users\%USERNAME%` 创建六类默认目录，导入完整备份并默认重启 Explorer，**不会自动搬回用户文件**。可用 `-RestoreProfileRoot <路径>` 显式改变恢复父目录。实际还原前，终端会显示这些变更及独立工具自删除结果，必须明确输入 `Y`、`Yes`（不区分大小写）或 `是` 才继续。

目标目录中的 `UserDirChanger还原工具.ps1` 或 `UserDirChanger还原工具.exe` 默认以 Restore 运行，优先使用同目录备份，成功后延时自删除，对应参考独立还原工具。

## 从源码打包
每次源码更新后，在项目根目录运行：

```powershell
pwsh -NoProfile -File .\Build.ps1
```

使用 Windows PowerShell 时，将 `pwsh` 换成 `powershell`。构建不需要全局安装模块，也不需要在每次构建时联网；入口版本、PS2EXE 模块版本和编译器 SHA-256 都会被校验。

每次构建生成并只保留最新的 `userdirchanger-v<版本>\` 版本包：
- `UserDirChanger.exe`：文件版本为 `<版本>.0`，启动时请求 UAC 管理员权限。
- `PS2EXE.LICENSE`：PS2EXE 的许可文本，不参与程序运行，用于随交付保留许可与声明信息。

新版本成功生成并校验后，构建脚本删除其他三段式版本目录。版本包纳入 Git，每次提交删除旧版本并加入新版本；项目根目录不复制 EXE。`Build.ps1`、`tools/ps2exe/` 和来源记录应保留。

## 与参考实现的差异
- 使用 PowerShell 直接创建恢复资源，不释放参考程序内嵌的 7-Zip 和压缩包。
- 确认、状态和执行过程全部使用 PowerShell 终端输入输出，不使用 AutoIt 图形界面、Windows Forms 或托盘通知。
- 保留已有备份，并实现跨目录失败回滚，不复制参考程序覆盖备份和无检查删源的高风险细节。
- `testdata/` 仅用于行为核对，不是运行时依赖。不要运行其中的 EXE 或导入其中的 `.reg`。
