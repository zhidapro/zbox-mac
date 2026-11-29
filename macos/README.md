# macOS 工程

从仓库根目录按 [构建和测试说明](../README.md) 操作。`Package.swift` 声明 SwiftPM 目标，`Sources/` 存放原生宿主、共享组件和轻应用，`WebTools/` 是 Web 轻应用资源。`scripts/build.py` 负责组装可运行的 Universal 应用包。
