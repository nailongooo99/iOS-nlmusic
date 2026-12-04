# GitHub Actions 工程路径修复（iOS 1.0）

针对构建日志 `xcodebuild: error: 'NailongMusic.xcodeproj' does not exist.`（退出码 66）。

## 修改
- `.github/workflows/build-ios.yml`：checkout 后先从当前提交的 Git 文件清单定位 `NailongMusic.xcodeproj/project.pbxproj`，优先仓库根目录；无根目录工程时允许唯一的嵌套工程；多个嵌套工程报错。输出提交 SHA、选定路径和缺失项。先检查输入，再执行 Xcode。所有构建步骤和 IPA 上传使用同一项目路径。
- `scripts/check-project.py`：检查工程中引用的文件是否存在；保留原 Swift 文件登记、版本和 plist 检查；支持工作流在仓库根目录、工程在子目录的结构。
- 未修改应用 Swift 源码、工程文件、iOS 16.0 部署目标、1.0 版本号、Xcode 27 runner 或签名逻辑。

## 上传
完整源码 ZIP 已取消最外层项目目录。解压后，将其内部所有文件（含隐藏 `.github` 和完整 `.xcodeproj`）合并到 Git 仓库根目录。不要只上传 ZIP。先备份本地及远程未合并的修改，不要强制推送。
如果当前仓库已经有完整源码，只需更新上述两个文件（工程嵌套时，check-project.py 位于工程目录内的 scripts 下；工作流仍位于仓库根目录）。如果工程文件确实没有提交，仍需恢复它们。
提交后触发新的构建；旧失败运行的 Re-run 不会使用新提交。

## 验证与限制
已在 Linux 环境对实际工作流定位步骤运行六种临时 Git 仓库测试：根目录、带空格嵌套目录、工程缺失、共享 scheme 缺失、工程引用的 Swift 文件缺失、多个嵌套工程。全部获得预期结果；YAML 解析与所有 run 脚本 bash 语法检查通过。
没有 Apple SDK / Xcode，不能在本环境执行模拟器构建、归档或签名；此修复不代表所有 Swift SDK 兼容问题已经验证。
