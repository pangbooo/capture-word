---
name: both-modes
description: 任何功能修改必须同时兼顾 local/Node 模式和 Swift app 模式，不能只改一侧
metadata:
  type: feedback
---

任何功能修改（配置、逻辑、默认值等）都必须同时兼顾两种运行模式，不能只改一侧就认为完成：

- **local/Node 模式**：`server.js`、`lib/*.js`、`config.local.json`（通过 `npm start` 或 `pkg` 打包后的 binary 运行）
- **Swift app 模式**：`app/Sources/main.swift`、`~/.japanese-capture/config.json`

**Why:** 之前多次出现只改了一侧导致另一侧不生效的问题：
- 添加 `deepseekModel` 配置时只改了 Node 侧，Swift app 的 `AppConfig` 和 `ensureDefaultConfig` 没有同步，导致打包后的 app 配置文件中缺失该字段
- 修改默认模型时只改了 `config.local.json`，忘记同步 `lib/config.js` 和 `main.swift`
- `build.sh` 跳过已存在的 Node binary，导致 JS 代码改动在打包后的 app 中不生效

**How to apply:** 每次修改前先确认改动涉及哪些文件，列一个清单确保两侧都覆盖。改完后 `npm test` 验证 Node 侧，`bash app/build.sh` 验证 Swift 侧能编译通过。

[[build-node-binary]] [[model-config-locations]]
