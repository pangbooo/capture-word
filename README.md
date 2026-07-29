# Mac Global Japanese Capture Tool

Select Japanese text in any Mac app, press `Command+J`, and save it to a local Markdown vault with Git backup.

## Files

- `server.js`: local Node service listening on `127.0.0.1:47321`.
- `hammerspoon-init.lua`: Hammerspoon global hotkey script.
- `vocabulary.md`: created in the vault after the first capture.
- `records.jsonl`: structured capture log, one JSON object per line.
- `sync.log`: Git/save error log.
- `config.example.json`: DeepSeek config template.
- `config.local.json`: your private DeepSeek config, ignored by Git.

## Requirements

- Node.js 18 or newer.
- Git.
- Hammerspoon installed and allowed in macOS Accessibility permissions.

## DeepSeek analysis

Copy the example config:

```sh
cp config.example.json config.local.json
```

Edit `config.local.json` and add your DeepSeek API key:

```json
{
  "deepseekApiKey": "your-deepseek-api-key",
  "deepseekModel": "deepseek-v4-flash"
}
```

You can also use an environment variable instead:

```sh
DEEPSEEK_API_KEY="your-deepseek-api-key" npm start
```

If no API key is configured, selected text is still saved immediately, but translation/kana/grammar analysis is skipped and logged to `sync.log`.

## Start the Node service

From this directory:

```sh
npm start
```

The default vaults are:

```text
~/Documents/JapaneseChatGPTVault  (Japanese)
~/Documents/EnglishCaptureVault   (English)
```

To use custom vaults:

```sh
JAPANESE_CAPTURE_DIR="$HOME/Documents/MyJapaneseVault" EN_CAPTURE_DIR="$HOME/Documents/MyEnglishVault" npm start
```

To change the hotkey (default `cmd+J`):

```sh
JAPANESE_CAPTURE_HOTKEY="cmd+shift+K" npm start
```

To start it automatically when you log in:

```sh
npm run install-launch-agent
```

To remove the auto-start service:

```sh
npm run uninstall-launch-agent
```

## Load the Hammerspoon hotkey

Open your Hammerspoon config:

```sh
open ~/.hammerspoon/init.lua
```

Add this line, changing the path if this folder moves:

```lua
dofile("/Users/pgg/Documents/Codex/2026-07-27/wo-x/outputs/japanese-capture-tool/hammerspoon-init.lua")
```

Reload Hammerspoon config. You should see a top-right on-screen alert:

```text
Japanese Capture: Loaded. Press Command+J to save selected text.
```

## Use it

1. Start the Node service with `npm start`.
2. Select text in any Mac app.
3. Press `Cmd+J` (or your configured hotkey).
4. Japanese captures go to `~/Documents/JapaneseChatGPTVault/vocabulary.md`.
5. English captures go to `~/Documents/EnglishCaptureVault/vocabulary.md`.

Each language has its own vault with independent Git history.

The tool temporarily uses `Cmd+C` to read the current selection, then restores the previous clipboard.
It also ignores repeated triggers within about 800ms to avoid accidental duplicate captures.
Captures from the same day are grouped under one `## YYYY-MM-DD` heading.
Each capture is saved first, then DeepSeek analysis is added to the same item in the background.

## Git backup

The service initializes a Git repository in the vault if needed.

If no remote exists, captures are committed locally only.

To enable cloud backup:

```sh
cd ~/Documents/JapaneseChatGPTVault
git remote add origin <your-private-repo-url>
git push -u origin main
```

After that, each capture attempts:

```sh
git add vocabulary.md records.jsonl sync.log
git commit -m "Add Japanese capture YYYY-MM-DD HH:mm"
git push origin main
```

If push fails, local saving still succeeds and the error is written to `sync.log`.

## Test

```sh
npm test
```
