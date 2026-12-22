---
name: zbox-light-app-dev
description: 新增、修改或修复 zbox macOS 轻应用时使用。先展示原型图，由用户确认后再开发、接入和验证。
---

# zbox 轻应用规划和开发

1. 阅读开发约定和 README 的轻应用开发流程。检查工作区改动，按目标功能查找同类轻应用、首页入口和可复用组件。[开发约定](../../../AGENTS.md) · [轻应用开发流程](../../../README.md#用-ai-开发和打包) · [宿主轻应用目录](../../../Sources/ZboxHost/HostTools.swift)
2. 说明目标场景、范围、运行方式、首页入口、设置、数据位置和权限。后台工作、剪贴板访问和外部请求按实际需要设计，写明触发条件。复用宿主的界面、图标和设置约定。
3. **生成并展示原型图。** 新建轻应用、调整已有功能和小范围修复都先向用户展示本次改动的原型图。小改动只画受影响的界面、操作或结果。新增或重做核心交互时，同时提供可操作的 HTML 原型，用合成数据演示启动、主要操作、结果、空状态和失败反馈，展示相关窗口、弹窗及浅色和深色外观。原生和 Web 轻应用都遵循此流程。
4. **等待用户确认。** 展示原型图后，请用户确认是否可以按图开发，并在此处暂停。用户提出修改时，先更新原型图并再次展示。只有用户明确确认当前版本后，才开始编写或修改产品代码。
5. 复用清单、运行时、设置、通信及动作类型。官方轻应用按需安装，登记[市场元数据](../../../scripts/market.py)和[打包版本](../../../scripts/build.py)。新包使用 `.zbox`，本地导入兼容旧 `.zhplugin`。安装和导入只准备载荷，执行业务前检查启停及权限。沿用运行时的数据路径，设置页与功能窗口共用业务数据。[运行时与数据路径](../../../Sources/ZboxHost/Runtime.swift) · [清单与原生协议](../../../Sources/ToolboxCore/Protocol.swift) · [Web 桥接](../../../Sources/WebContainer/Entry.swift)
6. 从源码根目录构建 Debug 版，按改动范围选择源码测试和图形会话回归。检查入口、关闭取消、停用、重复唤起、版本兼容、数据保留和升级回滚，以及浅色、深色、皮肤切换和中英文界面。市场回归用 `ZBOX_TEST_APP="$PWD/build-debug/zBox.app" python3 scripts/verify_market_flow.py`，独立包导入用 `ZBOX_TEST_APP="$PWD/build-debug/zBox.app" python3 scripts/verify_plugin_packages.py` 验证。集成脚本从测试目录准备回声和 Web 探针，长截图用例自动生成合成图片。交付时说明验证环境、未覆盖情况及独立轻应用版本。[构建入口](../../../docs/development.md#从源码构建) · [测试与验收脚本](../../../docs/development.md#目录与常用脚本) · [集成测试素材](../../../Tests/IntegrationSupport)
