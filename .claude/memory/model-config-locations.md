---
name: model-config-locations
description: 修改默认模型时需要同步更新三处文件
metadata:
  type: reference
---

修改默认 DeepSeek 模型时，必须同步更新以下三处：

1. `lib/config.js` — `DEFAULT_DEEPSEEK_MODEL` 常量（Node 服务端默认值）
2. `app/Sources/main.swift` — `ensureDefaultConfig()` 中的 `deepseekModel` 默认值（Swift app 首次创建配置时写入）
3. `config.local.json` — `deepseekModel` 字段（本地开发用，覆盖默认值）

三者不一致会导致不同运行模式下使用的模型不同。

[[build-node-binary]]
