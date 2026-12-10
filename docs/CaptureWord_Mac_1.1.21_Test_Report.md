# CaptureWord Mac 1.1.21 测试报告

2026-12-10 · macOS 15.6 · Apple Silicon（arm64）· 构建号 26

| 验收项 | 结果 | 实测范围 |
| --- | --- | --- |
| 同一句中的候选项 | 通过 | 模拟 DeepSeek 响应后，`malfunction`、`diagnose the malfunction` 和 `be about to` 分别列为候选。 |
| 独立保存 | 通过 | 先单独保存 `malfunction`，其余两项仍待处理。随后逐项保存短语和句型，重新读取测试词本数据后，三个词条各自保留类别、释义、原句和出处。 |
| 界面脚本和差异检查 | 通过 | `wordbook.js`、`popup.js` 语法检查和 `git diff --check` 通过。 |
| DMG 和 ZIP | 通过 | DMG 校验和通过并可只读挂载，ZIP 完整性检查通过并可解压。两份包内应用均为 1.1.21（26），签名校验通过，可执行文件与本次构建一致。 |
| 实际 DeepSeek 和安装后操作 | 待验证 | 本次使用模拟响应及隔离的词本数据。装好后可收藏 `We're about to diagnose the malfunction.`，在整句详情中分别勾选并保存三个候选。已有句子可点「重新生成释义」。 |
