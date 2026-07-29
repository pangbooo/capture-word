# CaptureWord

Select Japanese or English text in any Mac app, press `Option+W`, and save it to a local Markdown vault with Git backup and optional AI analysis.

## Quick Start (Standalone App)

1. Download `CaptureWord.dmg` from the latest release
2. Open the DMG, drag `CaptureWord.app` to Applications
3. Launch CaptureWord — a fishing net icon appears in the menu bar
4. Press `Option+W` to capture selected text

No dependencies needed — the app bundles Node.js as a binary.

### Configure

The first launch creates `~/.japanese-capture/config.json`:

```json
{
  "deepseekApiKey": "",
  "deepseekModel": "deepseek-v4-flash",
  "jaCaptureDir": "~/Documents/CaptureWord/ja",
  "enCaptureDir": "~/Documents/CaptureWord/en",
  "hotkey": "opt+W"
}
```

Add your DeepSeek API key for AI analysis (kana readings, translations, grammar breakdown). Without a key, text is still saved — analysis is simply skipped.

Edit `hotkey` to change the shortcut (e.g., `cmd+J`, `cmd+shift+K`). Format: `mod+key`.

## Dev Mode (Hammerspoon)

If you prefer the Hammerspoon-based setup:

### Requirements

- Node.js 18+
- Git
- [Hammerspoon](https://www.hammerspoon.org/)

### Start the Node service

```sh
npm start
```

### Load the Hammerspoon hotkey

Add to `~/.hammerspoon/init.lua`:

```lua
dofile("/path/to/captureword/hammerspoon-init.lua")
```

Reload Hammerspoon. You should see a notification: "Loaded. Press Option+W to save selected text."

### Environment variables

```sh
JAPANESE_CAPTURE_DIR=~/Documents/MyVault     # Japanese vault
EN_CAPTURE_DIR=~/Documents/MyEnglishVault     # English vault
JAPANESE_CAPTURE_HOTKEY=cmd+shift+K          # Custom hotkey
npm start
```

### Auto-start on login

```sh
npm run install-launch-agent
npm run uninstall-launch-agent    # Remove
```

## Vault Structure

Each language has its own vault with independent Git repos:

| Language | Default Path |
|----------|-------------|
| Japanese | `~/Documents/CaptureWord/ja` |
| English  | `~/Documents/CaptureWord/en` |

Within each vault:
- `vocabulary.md` — Captures grouped by date, with AI analysis in-place
- `records.jsonl` — Machine-readable capture log
- `sync.log` — Error log

## Git Backup

Each vault is auto-initialized as a Git repo. Commits happen on every capture. To enable cloud backup:

```sh
cd ~/Documents/CaptureWord/ja
git remote add origin <your-private-repo-url>
git push -u origin main
```

## AI Analysis

### Japanese captures
假名 (kana reading), 中文 (Chinese translation), 类型 (word type), 用法 (usage), 语法拆分 (grammar breakdown)

### English captures
- **Words**: 词性 (part of speech), 中文 (Chinese translation), 常用例句 (example sentences)
- **Sentences**: 中文 (Chinese translation), 语法分析 (word-by-word grammar — skipped for simple sentences)

Configure your API key in `~/.japanese-capture/config.json` or via the `DEEPSEEK_API_KEY` env var.

## Test

```sh
npm test
```

## Build from Source

```sh
bash app/build.sh      # Build .app bundle
bash app/package.sh    # Create DMG
```
