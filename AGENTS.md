# CaptureWord

开始变更前阅读 [产品需求](docs/REQUIREMENTS.md)，确认本次工作涉及 Mac、iPhone 还是同步。保持已确认的交互和设计，遇到平台限制时以产品需求里的保底流程为准。

## 代码入口

- `app/Sources/main.swift` 负责 Mac 菜单栏、Carbon 全局快捷键、AppKit 窗口、WebKit 消息桥、AI 请求编排和系统语音。
- `app/Sources/Selection.swift` 负责从前台 App 读取选区。先尝试 Accessibility，必要时模拟复制并恢复剪贴板。
- `app/Sources/Wordbook.swift` 定义词条、出处、文件夹和持久化，并封装系统钥匙串与 DeepSeek 客户端。
- `app/Resources/Interface/` 是 Mac 本地界面。HTML、CSS、JS 与小赖字体一起打包，主题变量统一在 `theme.css`。
- `server.js`、`lib/` 和 `hammerspoon-init.lua` 继续维护旧版 Markdown 工作流。Mac 独立应用通过 Swift 直接使用本地词本。

## 行为约定

- 快捷键收词先持久化原文，再尝试生成释义。API Key 缺失、网络或 AI 出错时，原文和出处仍可用。重新生成失败时保留已有释义。
- 保留收藏记录级的日期、出处和可用原句。重复收藏合并词条，不覆盖已有出处。修改或删除后，旧请求的结果不能覆盖新的词条内容。
- 本地词本写入采用原子替换。读取失败时保留原文件并提示用户。改数据结构时验证旧数据可读，以及失败后能重试。
- Key 存在系统钥匙串。用户已有旧版 Key 和快捷键可作初始配置。禁止把 Key 放进词本、日志或打包资源。原生端不把已保存的 Key 回传给界面。只有实际发起 AI 请求时才把选中文本及已保存的原句发给 DeepSeek。
- 把外部文字、出处和 AI 响应视为数据。WebKit 只读打包的资源和自己的页面消息，显示文本时转义 HTML。
- 保留简体中文的小赖字体与 OFL 许可。英文标题可使用系统 Comic Sans MS 并设本机备选字体。控件需要可键盘访问、可读标签和清晰的焦点样式。
- 新词本无旧 Markdown 导入。iPhone、跨设备同步、小组件和识物收词按产品需求分别推进。

## 构建和验证

- `bash app/build.sh` 构建本机架构的独立 Mac 应用到 `dist/CaptureWord.app`。如需构建其他架构，设置 `CAPTUREWORD_ARCH`。
- `bash app/package.sh` 可为已有构建生成 DMG。
- `npm test` 验证旧工作流。修改 Mac 界面时也运行 `node --check app/Resources/Interface/wordbook.js` 和 `node --check app/Resources/Interface/popup.js`。
- 手工验证从菜单栏打开、保存设置、筛选、编辑和收词浮层。用临时目录设置 `CAPTUREWORD_DATA_DIR` 隔离词本，或从命令行传入 `--wordbook` 启动时直接打开词本。
- 用真实辅助功能权限验证跨 App 选区和快捷键。AI 联调使用临时测试文字和有效 Key，并说明实际验证范围。
