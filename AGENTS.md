# zbox macOS 开发约定

- 产品名在用户界面中写作 `ZBox`，其他文档沿用小写 `zbox`。用户界面使用「轻应用」和 light app。保留已有 Bundle ID、IPC 字段、稳定 ID、数据路径和 ZIP 包内结构。新包使用小写 `.zbox`，本地导入兼容旧 `.zhplugin`。
- 实施前核对工作区已有改动。源码修改保持范围明确，按实际入口验证，并在交付时交代验证范围。[从源码构建](docs/development.md#从源码构建) · [源码测试与验收脚本](docs/development.md#目录与常用脚本)
- 宿主零预装。官方轻应用通过[签名目录](Sources/PluginPackages/CatalogStore.swift)按需安装和更新。普通导入保留 `official.*` 和 `dev.*` 命名空间限制。启动时不补装，不自动覆盖旧包。
- 轻应用复用统一安装、进程、通信和偏好机制。首页入口明确归入设置页、窗口或直接执行。鼠标和键盘走同一入口。全局快捷键沿用已有语义。设置页型停用后仍可打开设置，业务操作仍须检查安装和启用状态。[轻应用目录](Sources/ZboxHost/HostTools.swift) · [首页入口路由](Sources/ZboxHost/QuickAccess.swift)
- 轻应用设置一级分组按「基础设置、应用提醒、系统权限、外观界面、应用数据、应用快捷键」排列，隐藏不适用的分组。导航只高亮当前分组。编辑快捷键时保留窗口位置、尺寸和滚动位置，设置页与轻应用复用业务数据。
- 应用自建提醒沿用 [Web 容器关闭提醒](Sources/WebContainer/Entry.swift) 的布局。默认宽 400 pt，四周留 24 pt，高度随内容调整。按标题、正文、可选辅助说明、同一行右对齐按钮排列。按钮等宽等高，安全操作在右侧使用主题色，Esc 和默认回车走安全操作。主窗口可见时水平居中，弹窗中心位于主窗口从顶部向下三分之一处。系统权限提示和文件面板保留系统布局。
- 停用和卸载释放对应的后台资源，卸载默认保留业务数据。更新要保留启停状态和业务数据。[数据根与安装路径](Sources/ZboxHost/Runtime.swift) · [签名兼容校验](Sources/ToolboxCore/CodeIdentity.swift)
- 日常源码修改和调试构建沿用宿主版本。交付新宿主包时对照上一实际交付包统一确定宿主版本。业务代码、界面、资源、依赖或清单行为变更时同步递增受影响轻应用的版本，逐项检查共享组件的使用方。文档或测试变更沿用现有版本。[打包、签名与更新清单](docs/development.md#打包-macos-安装包)
- 项目 Skill 保存在 `.codex/skills/`。参见 [本地打包](.codex/skills/zbox-package/SKILL.md)、[轻应用开发与原型](.codex/skills/zbox-light-app-dev/SKILL.md) 和 [皮肤开发](.codex/skills/zbox-theme-generator/SKILL.md)。
