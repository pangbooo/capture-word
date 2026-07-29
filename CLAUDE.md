# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

A macOS tool that captures selected Japanese or English text from any app (via `Cmd+J`), saves it to a local Markdown vault with Git versioning, and optionally enriches each capture with AI analysis via the DeepSeek API.

- **Japanese**: kana reading, Chinese translation, grammar breakdown
- **English words**: part of speech, Chinese translation, example sentences
- **English sentences**: Chinese translation, word-by-word grammar analysis (skipped for simple sentences)

## Commands

```sh
npm start              # Start the Node service on 127.0.0.1:47321
npm test               # Run integration tests (uses temp vault directories)
npm run install-launch-agent    # Install launchd plist to auto-start on login
npm run uninstall-launch-agent  # Remove the launchd plist
```

To use custom vault directories or hotkey:
```sh
JAPANESE_CAPTURE_DIR="$HOME/Documents/MyJapaneseVault" \
EN_CAPTURE_DIR="$HOME/Documents/MyEnglishVault" \
JAPANESE_CAPTURE_HOTKEY="cmd+shift+K" \
npm start
```

## Project Structure

```
├── lib/
│   ├── config.js      # Env vars, vault paths, config loading
│   ├── vault.js       # File I/O, Git operations
│   ├── markdown.js    # Markdown formatting (pure functions)
│   └── analysis.js    # Language detection, DeepSeek prompts, normalization
├── server.js           # Core logic (save/analyze) + HTTP server
├── test.js
├── hammerspoon-init.lua
└── scripts/
```

## Architecture

Two components must both be running for the tool to work:

1. **Node server** (`server.js`) — HTTP server on `127.0.0.1:47321`. Exposes `GET /health` and `POST /capture`. The capture endpoint saves text to the language-appropriate vault and fires an async DeepSeek analysis that updates the same Markdown entry in-place.

2. **Hammerspoon hotkey** (`hammerspoon-init.lua`) — macOS Hammerspoon script. On load, fetches `/health` to get the configured hotkey (default `cmd+J`). Reads the current text selection via clipboard (Cmd+C), then POSTs to the Node server. Shows a floating webview toast notification for feedback.

### Vault structure

Each language has its own vault directory with independent Git repos:

| Language | Env var | Default |
|----------|---------|---------|
| Japanese | `JAPANESE_CAPTURE_DIR` | `~/Documents/JapaneseChatGPTVault` |
| English | `EN_CAPTURE_DIR` | `~/Documents/EnglishCaptureVault` |

Within each vault:
- `vocabulary.md` — Human-readable Markdown, captures grouped under `## YYYY-MM-DD` headings. Each capture is wrapped in `<!-- capture:<uuid> -->` / `<!-- /capture:<uuid> -->` comments for in-place updates.
- `records.jsonl` — Machine-readable log, one JSON object per line (append-only).
- `sync.log` — Git/save error log.
- `.git/` — Auto-initialized Git repo. Commits and pushes on every capture.

### Configurable hotkey

Env var: `JAPANESE_CAPTURE_HOTKEY` (default: `cmd+J`). Format: `mod+key` (e.g., `cmd+shift+K`). The server exposes it via `/health`, and the Hammerspoon script auto-reads it on load.

### Data flow

1. User selects text → presses `Cmd+J`
2. Hammerspoon reads selection via clipboard, POSTs to `/capture` with `{ text, appName, windowTitle, capturedAt }`
3. `saveRecord()` appends a new entry to both `vocabulary.md` (with `analysis: pending`) and `records.jsonl`, then git-commits
4. In the background, `analyzeAndUpdate()` calls DeepSeek, then replaces the capture block in `vocabulary.md` with analysis results, appends the completed record to `records.jsonl`, and git-commits again. Analysis format depends on detected language:
   - Japanese: 假名, 中文, 类型, 用法, 语法拆分
   - English word: 词性, 中文, 常用例句
   - English sentence: 中文, 语法分析 (skipped for simple sentences)

### Key modules in server.js

- `getVaultDir(language)` / `getVocabFile(language)` / `getRecordsFile(language)` / `getLogFile(language)` — Resolve vault paths per language.
- `saveRecord(input, options)` — Core save logic. Detects language via `detectLanguage()`, stores it in `record.language`. Saves to the language-specific vault. Pass `{ analyze: false }` to skip DeepSeek analysis.
- `detectLanguage(text)` — Classifies text as `"japanese"` or `"english"` using CJK/kana character ratio threshold (>= 15% → Japanese).
- `detectEnglishType(text)` — Classifies English text as `"word"` (single token) or `"sentence"` (multiple tokens).
- `analyzeAndUpdate(record, options)` — Runs analysis and updates the Markdown file in-place. Accepts `options.analyzer` to inject a mock for testing.
- `callDeepSeek(text, config)` — Detects language internally, selects the appropriate prompt and system message, calls the DeepSeek API, and normalizes the response.
- `replaceCaptureBlock(record, analysis)` — Finds the `<!-- capture:id -->` block in the language-specific `vocabulary.md` and replaces its content (used to update pending → completed).
- Language-specific functions use a dispatcher pattern: `buildAnalysisPrompt`, `normalizeAnalysis`, and `markdownAnalysisLines` all delegate to language-specific implementations based on the `language` field.

### Config

`config.local.json` (gitignored, see `config.example.json` for template):

```json
{
  "deepseekApiKey": "sk-xxx",
  "deepseekModel": "deepseek-v4-flash",
  "jaCaptureDir": "~/Documents/JapaneseChatGPTVault",
  "enCaptureDir": "~/Documents/EnglishCaptureVault",
  "hotkey": "cmd+J"
}
```

Priority: **env var > config.local.json > default**. `~` in paths is auto-expanded.
