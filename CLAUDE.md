# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

CaptureWord — a macOS tool that captures selected Japanese or English text from any app (via `Option+W`), saves it to a local Markdown vault with Git versioning, and optionally enriches each capture with AI analysis via the DeepSeek API.

- **Japanese**: kana reading, Chinese translation, grammar breakdown
- **English words**: part of speech, Chinese translation, example sentences
- **English sentences**: Chinese translation, word-by-word grammar analysis (skipped for simple sentences)

Two modes: **Standalone Swift App** (menu bar app, native toast, no dependencies — recommended) and **Hammerspoon** (dev/legacy).

## Commands

```sh
npm start              # Start the Node service on 127.0.0.1:47321 (dev / Hammerspoon mode)
npm test               # Run integration tests (uses temp vault directories)
npm run install-launch-agent    # Install launchd plist to auto-start Node server on login
npm run uninstall-launch-agent  # Remove the launchd plist
```

### Building the standalone app

```sh
bash app/build.sh      # Build Swift app + pkg Node binary → dist/CaptureWord.app
bash app/package.sh    # Package the .app into dist/CaptureWord.dmg
```

The standalone app bundles the Node server as a binary (via `pkg`) so users don't need Node.js installed.

## Project Structure

```
├── app/
│   ├── Sources/main.swift     # Swift macOS app: menu bar, hotkey, toast, server manager
│   ├── Package.swift           # Swift Package Manager manifest (macOS 13+)
│   ├── icon/                   # App icon source files (from Noun Project)
│   │   ├── app-icon.png        #   512x512 PNG → sips resized for .icns
│   │   └── menubar-icon.png    #   Menu bar icon (transparent bg, white lines)
│   ├── build.sh                # Build .app bundle (Swift + pkg Node binary + icon)
│   └── package.sh              # Package .app into DMG for distribution
├── dist/                       # Build output (gitignored)
│   ├── CaptureWord.app         # Standalone .app bundle
│   ├── CaptureWord.dmg         # DMG for distribution
│   └── japanese-capture-server # Node server binary (pkg output)
├── lib/
│   ├── config.js      # Env vars, vault paths, config loading
│   ├── vault.js       # File I/O, Git operations
│   ├── markdown.js    # Markdown formatting (pure functions)
│   └── analysis.js    # Language detection, DeepSeek prompts, normalization
├── server.js           # Core logic (save/analyze) + HTTP server
├── hammerspoon-init.lua # Alternative: Hammerspoon hotkey + hs.canvas notification
├── test.js
└── scripts/
    ├── install-launch-agent.sh
    └── uninstall-launch-agent.sh
```

## Architecture

### Mode 1: Standalone Swift App (recommended)

A native macOS menu bar app that handles everything:

1. **Swift app** (`app/Sources/main.swift`) — Menu bar icon (fishing net, loaded from `menubar-icon.png`). Uses Carbon `RegisterEventHotKey` for the global hotkey, `CGEvent` to simulate Cmd+C for reading the selection, and `NSPanel` with `NSVisualEffectView` for a native macOS toast. The toast is clickable — clicking opens the saved `vocabulary.md` file. Also manages the Node server as a child `Process` (`ServerManager`).

Key Swift classes:
- `AppDelegate` — Menu bar setup, app lifecycle, hotkey registration, capture orchestration.
- `ServerManager` — Launches/stops the Node server binary as a child `Process`. Posts captures via `URLSession`. Parses `files.vocabulary` from the response for toast click-to-open.
- `HotkeyManager` — Carbon `RegisterEventHotKey` wrapper with `EventHandlerRef` callback.
- `SelectionReader` — Simulates Cmd+C via `CGEvent`, reads `NSPasteboard`.
- `ToastWindow` — `NSPanel` with `NSVisualEffectView` (hudWindow material), auto-dismiss 2.5s. When `filePath` is provided, an invisible `NSView` overlay with `NSClickGestureRecognizer` opens the file on click.
- `ClickHandler` — NSObject helper retained via `objc_setAssociatedObject` to handle toast click-to-open.
- `AppConfig` — Codable config read/written to `~/.japanese-capture/config.json`.

### Mode 2: Hammerspoon (dev / legacy)

1. **Node server** (`server.js`) — HTTP server on `127.0.0.1:47321`. Exposes `GET /health` and `POST /capture`.
2. **Hammerspoon hotkey** (`hammerspoon-init.lua`) — Reads the configured hotkey from `/health`, simulates Cmd+C for selection, POSTs to the server, shows an `hs.canvas`-based toast with an invisible click overlay.

### Vault structure

| Language | Env var | Default |
|----------|---------|---------|
| Japanese | `JAPANESE_CAPTURE_DIR` | `~/Documents/CaptureWord/ja` |
| English | `EN_CAPTURE_DIR` | `~/Documents/CaptureWord/en` |

Within each vault:
- `vocabulary.md` — Human-readable Markdown, captures grouped under `## YYYY-MM-DD` headings. Each capture is wrapped in `<!-- capture:<uuid> -->` / `<!-- /capture:<uuid> -->` comments for in-place updates.
- `records.jsonl` — Machine-readable log, one JSON object per line (append-only).
- `sync.log` — Git/save error log.
- `.git/` — Auto-initialized Git repo. Commits on every capture, pushes if a remote is configured.

### Data flow

1. User selects text → presses `Option+W`
2. Swift app (or Hammerspoon) reads selection via simulated Cmd+C, POSTs to `/capture` with `{ text, appName, windowTitle, capturedAt }`
3. `saveRecord()` appends to `vocabulary.md` (with `analysis: pending`) and `records.jsonl`, then git-commits
4. In the background, `analyzeAndUpdate()` calls DeepSeek, replaces the capture block in `vocabulary.md`, appends the completed record to `records.jsonl`, and git-commits again
   - Japanese: 假名, 中文, 类型, 用法, 语法拆分
   - English word: 词性, 中文, 常用例句
   - English sentence: 中文, 语法分析 (skipped for simple sentences)

### Config

Two config file locations (merged):

1. `config.local.json` (gitignored, project root)
2. `~/.japanese-capture/config.json` (user-level, auto-created by Swift app on first launch)

```json
{
  "deepseekApiKey": "sk-xxx",
  "deepseekModel": "deepseek-v4-flash",
  "jaCaptureDir": "~/Documents/CaptureWord/ja",
  "enCaptureDir": "~/Documents/CaptureWord/en",
  "hotkey": "opt+W"
}
```

Priority: **env var > config.local.json > ~/.japanese-capture/config.json > defaults**. `~` in paths is auto-expanded.

The Swift app reads/writes `~/.japanese-capture/config.json`; the Node server reads both files (via `lib/config.js` and `lib/analysis.js`).

### Key modules in server.js

- `getVaultDir(language)` / `getVocabFile(language)` / `getRecordsFile(language)` / `getLogFile(language)` — Resolve vault paths per language.
- `saveRecord(input, options)` — Core save logic. Detects language, saves to the language-appropriate vault. Pass `{ analyze: false }` to skip DeepSeek.
- `detectLanguage(text)` — CJK/kana ratio >= 15% → Japanese, otherwise English.
- `analyzeAndUpdate(record, options)` — Runs DeepSeek analysis and updates the Markdown file in-place. Accepts `options.analyzer` to inject a mock for testing.
- `replaceCaptureBlock(record, analysis)` — Finds the `<!-- capture:id -->` block in `vocabulary.md` and replaces its content.
- Language-specific functions use a dispatcher pattern: `buildAnalysisPrompt`, `normalizeAnalysis`, and `markdownAnalysisLines`.

### App icon

The app icon is a fishing net from [The Noun Project](https://thenounproject.com/icon/net-fishing-8372344/). Source PNGs live in `app/icon/`. The build script:
1. Uses `sips -z` to resize `app-icon.png` to all iconset sizes
2. Re-encodes with `sips -s format png` to strip EXIF metadata
3. Runs `iconutil -c icns` to create `AppIcon.icns`
4. Copies `menubar-icon.png` to `Contents/Resources/` for the menu bar

The iconset must be built in a directory whose name ends with `.iconset` (iconutil requirement).

### Distribution build

1. `pkg server.js --targets node22-macos-arm64` → `dist/japanese-capture-server`
2. `swift build -c release --arch arm64` → app binary
3. `.app` bundle assembled with both binaries, `Info.plist` (`LSUIElement = true`), and generated `AppIcon.icns`
4. `hdiutil create` → `dist/CaptureWord.dmg`

Update the Node binary with a new `pkg` build whenever `server.js` or `lib/*.js` changes.
