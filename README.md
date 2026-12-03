# CaptureWord

CaptureWord is a macOS menu bar app for looking up and saving selected English, Japanese, and Chinese text. The independent Mac app keeps a searchable local wordbook and can generate explanations with DeepSeek.

## Use on Mac

1. Open `CaptureWord.app`. The first-run guide walks through Accessibility, input and output languages, and the optional DeepSeek API Key. Open the wordbook or Settings later from the menu bar bookmark.
2. In **System Settings → Privacy & Security → Accessibility**, enable CaptureWord. If it is missing, add the app from the folder where you intend to run it. After replacing an older build, macOS may require removing the old Accessibility entry and adding the current app again.
3. Select text in another app and press `Option + W` or the shortcut configured in **设置**.
4. Read the result beside the selection. Quick results appear directly. After about 500 ms, a pending lookup displays a loading popup. Each loading or result popup closes three seconds after it appears. **查看详情** opens the entry in the wordbook.
5. Add a DeepSeek API Key in **设置** if you want explanations. You can use Command+V or **粘贴**. The app can save original text while offline or without a Key.

In the sidebar, use **按出处** to rename or group websites and apps. Drag an origin into an origin folder or use its context menu. **我的文件夹** holds folders of individual words.

The app stores the wordbook at `~/Library/Application Support/CaptureWord/wordbook.json`. Saved keys use the system Keychain. Existing settings in `~/.japanese-capture/config.json` can supply an initial shortcut, Key, and model. The app creates an empty wordbook on first use.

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

See [product requirements](docs/REQUIREMENTS.md) and [project guidance](AGENTS.md) for the roadmap and Mac verification steps.

## Run on iPhone

Open [CaptureWord.xcodeproj](ios/CaptureWord.xcodeproj) in Xcode and run the **CaptureWord** scheme on an iPhone simulator or an iPhone with iOS 17 or later. For a physical device, select your signing team in the iOS target.

Use **＋** to paste or enter text. For capture from another app, open **设置 → 设置快捷收词** for clipboard, Back Tap, Action Button, and Share Sheet setup. The **查词并收藏** action returns the lookup result to Shortcuts and can show a result notification when enabled. Add a local DeepSeek API Key in **设置** to generate definitions.

The iPhone build uses a local wordbook. iCloud sync is pending.
