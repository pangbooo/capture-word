# CaptureWord Mac 1.1.19 测试报告

验证日期为 2026 年 12 月 9 日。发行代码为 `daa0f176b955057e6a9d0f858f79ed94d10a8913`，应用版本为 1.1.19，构建号为 24。环境为 Apple 芯片 Mac、macOS 15.6（24G84）。功能测试使用隔离词本及测试副本，覆盖视频功能开发期间的增量实现。发行包另行校验。用户在安装 1.1.19 后反馈播放功能正常。

## 构建与发布

| 项目 | 结果 |
| --- | --- |
| Mac 构建，`wordbook.js`、`popup.js`、`video.js` 语法检查 | 通过 |
| DMG 校验和、只读挂载与 Applications 快捷方式 | 通过 |
| ZIP 完整性与解压 | 通过 |
| 包内版本、临时签名、主程序与界面资源 | 两个包均为 1.1.19（24），严格签名校验和文件比对通过 |
| 包内运行时 | 两个包均可运行 yt-dlp、FFmpeg 与 ffprobe。用测试 WebM 验证了音轨读取、音量处理与 WAV 输出 |
| GitHub 发布 | `v1.1.19` 指向上述提交。两个附件的大小和 SHA-256 与本地安装包一致 |

| 文件 | SHA-256 |
| --- | --- |
| `CaptureWord-Mac-1.1.19.dmg` | `0b33e25cda86520478a95a8490d294cd9aec2a0ee8c8e5b7cffcbc4b73995425` |
| `CaptureWord-Mac-1.1.19.zip` | `41cce512372d01b8324882fe80e4dadea4d1ea1ac8d9b5b01cb4360c4a6dddf3` |

## 功能验证

| 场景 | 实测结果 |
| --- | --- |
| 视频字幕轨 | 粘贴 YouTube 的《Me at the zoo》链接后，成功读取英文字幕并显示逐句列表。逐句保存、忽略和改归档通过 |
| 在线字幕 | 网页提取失败后，使用简写 `IT Crowd`、`S01E01` 和英语匹配到《The IT Crowd》，得到 474 行在线字幕 |
| 本机转录 | 确认 31 秒的 WebM 只有视频与音频轨。在线字幕未匹配时进入本机转录。开头短段重试后的版本识别出 8 行，首条时间约 0.6 秒，末段对白也有输出 |
| 单句收藏与忽略 | 留空集数的普通视频可直接收藏并按标题归档。忽略状态和已收藏句子在重开词本后仍可见 |
| 提取历史与缓存 | 重启后用同一网址和语言复用结果。旧版转录重新提取后更新原历史记录。右键删除历史后，已收藏的句子仍在词本 |
| 标题、来源与重命名 | 历史列表与详情显示相同的剧名及季集号，来源区保留原网页标题与域名。右键重命名后两处标题同步变化，重新读取词本后保留自定义名称 |
| 两处对白播放 | 视频模式和提取历史分别验证了双击朗读当前句、播放整篇、空格暂停与继续、停止。验证观察了系统语音实际开始朗读与句子顺序，并验证了提取历史中的整篇播完。回车朗读及输入框中的空格行为也在同一次测试中覆盖 |

公开样本可用来重跑主要路径。 [YouTube 字幕样本](https://www.youtube.com/watch?v=jNQXAC9IVRw) · [31 秒转录样本](https://upload.wikimedia.org/wikipedia/commons/9/9e/James_Cromwell_addresses_crowd_at_Utah_capitol.webm)

## 本次覆盖边界

- 本机转录主要验证英文样本。日语、中文、较长视频和其他网站的端到端覆盖仍待补充。
- 既有跨 App 收词、Chrome 真机暂停与续播、真实 DeepSeek 请求、iPhone 与同步功能，本次沿用历史记录，尚待在 1.1.19 重跑。Chrome 同时启用辅助功能及屏幕录制后的实机复测仍待记录。
- macOS 13 和另一台 Mac 首次安装时的 Gatekeeper 行为尚待验证。

[产品需求](REQUIREMENTS.md) · [Mac 界面设计](MAC_DESIGN.md) · [Mac 1.1.12 测试报告](CaptureWord_Mac_1.1.12_Test_Report.md) · [v1.1.19 Release](https://github.com/pangbooo/capture-word/releases/tag/v1.1.19)
