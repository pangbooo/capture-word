# CaptureWord

CaptureWord is a macOS menu bar app for looking up and saving selected English, Japanese, and Chinese text. The independent Mac app keeps a searchable local wordbook and can generate explanations with DeepSeek.

## Use on Mac

1. Open `CaptureWord.app`. The first-run guide walks through Accessibility, input and output languages, and the optional DeepSeek API Key. Open the wordbook or Settings later from the menu bar bookmark.
2. In **System Settings → Privacy & Security → Accessibility**, enable CaptureWord. If it is missing, add the app from the folder where you intend to run it. After replacing an older build, macOS may require removing the old Accessibility entry and adding the current app again.
3. Select text in another app and press `Option + W` or the shortcut configured in **设置**.
4. Read the result beside the selection. Quick results appear directly. After about 500 ms, a pending lookup displays a loading popup. Each loading or result popup closes three seconds after it appears. **查看详情** opens the entry in the wordbook.
5. Add a DeepSeek API Key in **设置** if you want explanations. You can use Command+V or **粘贴**. The app can save original text while offline or without a Key.

In the sidebar, use **按出处** to rename or group websites and apps. Drag an origin into an origin folder or use its context menu. **我的文件夹** holds folders of individual words.

The app stores the wordbook at `~/Library/Application Support/CaptureWord/wordbook.json`. Saved keys use the system Keychain. Existing settings in `~/.japanese-capture/config.json` can supply an initial shortcut, Key, and model. The app starts with an empty wordbook and does not import old Markdown.

```mermaid
flowchart TD
    Selection["Select text and press the shortcut"] --> Capture["Read selection and available context"]
    Capture --> Save["Save to the local wordbook"]
    Save --> Lookup{"AI available?"}
    Lookup -->|Yes| Analyze["Ask DeepSeek and save the result"]
    Lookup -->|No| Original["Show saved original text"]
    Analyze --> Detail["Show the lookup result"]
    Analyze -->|Request failed| Original
```

## Build and package

Requires a Mac with Xcode or the Swift command-line tools and macOS 13 or later.

```sh
bash app/build.sh
bash app/package.sh
```

The binary and bundled interface are built into `dist/CaptureWord.app`. The build uses the Mac's current architecture by default. Set `CAPTUREWORD_ARCH` to build for another architecture. The local build is ad hoc signed.

## Legacy Hammerspoon mode

The original Markdown workflow uses Node.js 18+, Git and [Hammerspoon](https://www.hammerspoon.org/). It is separate from the Mac wordbook.

1. Run `npm start`.
2. Add `dofile("/path/to/captureword/hammerspoon-init.lua")` to `~/.hammerspoon/init.lua`, then reload Hammerspoon.
3. Select text and trigger the configured hotkey. The service writes to the language vault as before.

The legacy defaults are `~/Documents/CaptureWord/ja` and `~/Documents/CaptureWord/en`. The vault contains `vocabulary.md`, `records.jsonl`, and `sync.log`. Environment variables `JAPANESE_CAPTURE_DIR`, `EN_CAPTURE_DIR`, and `JAPANESE_CAPTURE_HOTKEY` override the paths and shortcut. The service can be configured with `config.local.json`, the user config file, or environment variables. Use `npm run install-launch-agent` or `npm run uninstall-launch-agent` to control legacy launch on login.

Run `npm test` to test the legacy service. See [product requirements](docs/REQUIREMENTS.md) and [project guidance](AGENTS.md) for the roadmap and Mac verification steps.
