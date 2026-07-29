local serverHost = "127.0.0.1"
local serverPort = 47321
local endpoint = "http://" .. serverHost .. ":" .. serverPort .. "/capture"
local healthEndpoint = "http://" .. serverHost .. ":" .. serverPort .. "/health"
local hotkeyMods = { "cmd" }
local hotkeyKey = "J"
local hotkeyBinding = nil
local lastCaptureAt = 0
local debounceSeconds = 0.8
local activeAlert = nil

local function htmlEscape(value)
  return tostring(value)
    :gsub("&", "&amp;")
    :gsub("<", "&lt;")
    :gsub(">", "&gt;")
    :gsub('"', "&quot;")
    :gsub("'", "&#39;")
end

local function closeAlert()
  if activeAlert then
    activeAlert:delete()
    activeAlert = nil
  end
end

local function notify(title, message)
  closeAlert()

  local screenFrame = hs.screen.mainScreen():frame()
  local width = 360
  local height = 86
  local margin = 18
  local topOffset = 44
  local rect = {
    x = screenFrame.x + screenFrame.w - width - margin,
    y = screenFrame.y + topOffset,
    w = width,
    h = height,
  }

  local html = string.format([[
<!doctype html>
<html>
<head>
<meta charset="utf-8">
<style>
  html, body {
    margin: 0;
    width: 100%%;
    height: 100%%;
    overflow: hidden;
    background: transparent;
    font-family: -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif;
  }
  .toast {
    box-sizing: border-box;
    width: 100%%;
    height: 100%%;
    padding: 13px 16px;
    border-radius: 14px;
    background: rgba(246, 246, 246, 0.96);
    border: 1px solid rgba(0, 0, 0, 0.12);
    box-shadow: 0 18px 45px rgba(0, 0, 0, 0.24);
    color: #1d1d1f;
  }
  .title {
    font-size: 13px;
    font-weight: 700;
    line-height: 18px;
    margin-bottom: 4px;
  }
  .message {
    font-size: 13px;
    line-height: 18px;
    display: -webkit-box;
    -webkit-line-clamp: 2;
    -webkit-box-orient: vertical;
    overflow: hidden;
    word-break: break-word;
  }
</style>
</head>
<body>
  <div class="toast">
    <div class="title">%s</div>
    <div class="message">%s</div>
  </div>
</body>
</html>
]], htmlEscape(title), htmlEscape(message))

  activeAlert = hs.webview.new(rect)
    :windowStyle({ "borderless", "nonactivating" })
    :allowTextEntry(false)
    :html(html)
    :level(hs.drawing.windowLevels.floating)
    :show()

  hs.timer.doAfter(2.0, closeAlert)
end

local function activeContext()
  local app = hs.application.frontmostApplication()
  local window = hs.window.frontmostWindow()

  return {
    appName = app and app:name() or "Unknown",
    windowTitle = window and window:title() or "Unknown",
    capturedAt = os.date("!%Y-%m-%dT%H:%M:%SZ"),
  }
end

local function readSelectionViaClipboard()
  local oldClipboard = hs.pasteboard.getContents()
  local oldChangeCount = hs.pasteboard.changeCount()

  hs.eventtap.keyStroke({ "cmd" }, "C", 0)
  hs.timer.usleep(180000)

  local selectedText = hs.pasteboard.getContents()
  local newChangeCount = hs.pasteboard.changeCount()

  if oldClipboard ~= nil then
    hs.pasteboard.setContents(oldClipboard)
  else
    hs.pasteboard.clearContents()
  end

  if newChangeCount == oldChangeCount then
    return ""
  end

  return selectedText or ""
end

local function jsonEscape(value)
  return hs.json.encode(value)
end

local function captureSelection()
  local now = hs.timer.secondsSinceEpoch()
  if now - lastCaptureAt < debounceSeconds then
    return
  end
  lastCaptureAt = now

  local selectedText = readSelectionViaClipboard()
  selectedText = selectedText:gsub("^%s+", ""):gsub("%s+$", "")

  if selectedText == "" then
    notify("Japanese Capture", "No selected text.")
    return
  end

  local payload = activeContext()
  payload.text = selectedText

  hs.http.asyncPost(endpoint, jsonEscape(payload), {
    ["Content-Type"] = "application/json",
  }, function(status, body, _headers)
    if status == 200 then
      local preview = selectedText
      if #preview > 40 then
        preview = preview:sub(1, 40) .. "..."
      end
      notify("Japanese Capture", "Saved, analyzing: " .. preview)
      return
    end

    local message = "Save failed. Is the Node service running?"
    if body and body ~= "" then
      message = message .. " " .. body
    end
    notify("Japanese Capture", message)
  end)
end

local function bindHotkey(mods, key)
  if hotkeyBinding then
    hotkeyBinding:delete()
    hotkeyBinding = nil
  end
  hotkeyMods = mods
  hotkeyKey = key
  hotkeyBinding = hs.hotkey.bind(mods, key, captureSelection)
end

local function parseHotkey(hotkeyStr)
  local parts = {}
  for part in hotkeyStr:gmatch("[^+]+") do
    table.insert(parts, part)
  end
  if #parts < 2 then return nil end
  local key = parts[#parts]:upper()
  local mods = {}
  for i = 1, #parts - 1 do
    table.insert(mods, parts[i]:lower())
  end
  return { mods = mods, key = key }
end

bindHotkey(hotkeyMods, hotkeyKey)
notify("Japanese Capture", "Loaded. Press Command+J to save selected text.")

hs.http.asyncGet(healthEndpoint, nil, function(status, body)
  if status == 200 then
    local ok, data = pcall(hs.json.decode, body)
    if ok and data.hotkey then
      local parsed = parseHotkey(data.hotkey)
      if parsed then
        bindHotkey(parsed.mods, parsed.key)
        notify("Japanese Capture", "Loaded. Press " .. data.hotkey .. " to save selected text.")
      end
    end
  end
end)
