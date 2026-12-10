# CaptureWord Mac 1.1.22 测试报告

2026-12-10 · macOS 15.6 · Apple Silicon（arm64）· 构建号 27

| 验收项 | 结果 | 实测范围 |
| --- | --- | --- |
| 超过 12 项的列表与全选 | 通过 | 在界面脚本测试中，18 个候选各占一行。全选后显示「已选 18 个」，点击「保存」一次发送 18 个候选标识。 |
| 批量收藏与略过 | 通过 | 模拟 DeepSeek 返回后，18 个有效候选可批量保存或略过。重新读取隔离词本后，处理状态正确，保存的词条保留原句和出处。重复项及无原文依据的候选仍会过滤。 |
| 界面脚本和差异检查 | 通过 | `wordbook.js`、`popup.js` 语法检查和 `git diff --check` 通过。 |
| DMG 和 ZIP | 通过 | 两份包均通过完整性校验。只读挂载 DMG 和解压 ZIP 后，包内应用均为 1.1.22（27）、arm64，签名校验通过，可执行文件与本次构建一致。 |
| 实际 DeepSeek 和安装后操作 | 待验证 | 本次使用模拟 AI 响应。真实候选数量依 DeepSeek 对原句的分析而定。已有句子可点「重新生成释义」。 |

## 安装后试用句

> We're about to diagnose the malfunction, calibrate the oscilloscope probe for attenuation and impedance, recalibrate the transceiver oscillator for suppression, and mitigate interference, reverberation, and distortion from a flaky connection.

打开整句详情，若候选超过 12 项，勾选标题旁的全选框并点「保存」。检查计数是否与列表相符，以及第 13 项之后的词条是否也已收藏。
