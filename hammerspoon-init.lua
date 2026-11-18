local serverHost = "127.0.0.1"
local serverPort = 47321
local endpoint = "http://" .. serverHost .. ":" .. serverPort .. "/capture"
local healthEndpoint = "http://" .. serverHost .. ":" .. serverPort .. "/health"
local hotkeyMods = { "alt" }
local hotkeyKey = "W"
local hotkeyBinding = nil
local lastCaptureAt = 0
local debounceSeconds = 0.8
local activeAlert = nil

local function isDarkMode()
  local _, result = hs.osascript.applescript([[
    tell application "System Events"
      tell appearance preferences
        return dark mode
      end tell
    end tell
  ]])
  return result == "true"
end

local function closeAlert()
  if activeAlert then
    activeAlert:delete()
    activeAlert = nil
  end
end

local function notify(title, message, filePath)
  closeAlert()

  local screenFrame = hs.screen.mainScreen():frame()
  local width = 344
  local height = 84
  local margin = 16
  local topOffset = 44
  local x = screenFrame.x + screenFrame.w - width - margin
  local y = screenFrame.y + topOffset
  local dark = isDarkMode()

  local bodyText = message
  local cutoff = utf8.offset(bodyText, 51)
  if cutoff and cutoff <= #bodyText then
    bodyText = bodyText:sub(1, cutoff - 1) .. "..."
  end

  local rect = hs.geometry.rect(x, y, width, height)
  local canvas = hs.canvas.new(rect)

  local bgColor, strokeColor, textColor, subColor, iconColor
  if dark then
    bgColor = { red = 0.125, green = 0.125, blue = 0.133, alpha = 0.84 }
    strokeColor = { red = 1, green = 1, blue = 1, alpha = 0.10 }
    textColor = { red = 0.961, green = 0.961, blue = 0.969, alpha = 1 }
    subColor = { red = 0.631, green = 0.631, blue = 0.651, alpha = 1 }
    iconColor = { red = 0.898, green = 0.898, blue = 0.918, alpha = 1 }
  else
    bgColor = { red = 1, green = 1, blue = 1, alpha = 0.82 }
    strokeColor = { red = 0, green = 0, blue = 0, alpha = 0.08 }
    textColor = { red = 0.114, green = 0.114, blue = 0.122, alpha = 1 }
    subColor = { red = 0.431, green = 0.431, blue = 0.451, alpha = 1 }
    iconColor = { red = 0.302, green = 0.302, blue = 0.322, alpha = 1 }
  end

  canvas:appendElements({
    -- Shadow
    {
      type = "rectangle",
      action = "fill",
      fillColor = { red = 0, green = 0, blue = 0, alpha = 0.15 },
      roundedRectRadii = { xRadius = 16, yRadius = 16 },
      frame = { x = 0, y = 6, w = width, h = height },
    },
    -- Background (clickable)
    {
      type = "rectangle",
      action = "fillAndStroke",
      fillColor = bgColor,
      strokeColor = strokeColor,
      strokeWidth = 0.5,
      roundedRectRadii = { xRadius = 16, yRadius = 16 },
      frame = { x = 0, y = 0, w = width, h = height },
      trackMouseUp = true,
    },
    -- Title
    {
      type = "text",
      text = "Capture",
      textFont = "SF Pro Text",
      textSize = 12,
      textColor = subColor,
      textAlignment = "left",
      frame = { x = 20, y = 14, w = 304, h = 20 },
    },
    -- Message body
    {
      type = "text",
      text = bodyText,
      textFont = "SF Pro Text",
      textSize = 14,
      textColor = textColor,
      textAlignment = "left",
      frame = { x = 20, y = 30, w = 304, h = 40 },
    },
  })

  canvas:level(hs.drawing.windowLevels.floating)
  canvas:behavior({ "transient", "canJoinAllSpaces" })

  local folderPath = filePath and filePath:match("^.*/")
  if folderPath then
    canvas:mouseCallback(function(_, msg)
      if msg == "mouseUp" then
        hs.task.new("/usr/bin/open", nil, { folderPath }):start()
        closeAlert()
      end
    end)
  end

  canvas:show()

  activeAlert = canvas

  hs.timer.doAfter(2.5, closeAlert)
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
      local savedText = selectedText
      local filePath = nil
      local ok, data = pcall(hs.json.decode, body)
      if ok and type(data) == "table" then
        if data.skipped then
          notify("Japanese Capture", "Skipped common English word.")
          return
        end
        savedText = data.record and data.record.text or selectedText
        filePath = data.files and data.files.vocabulary
      end
      notify("Japanese Capture", "Saved, analyzing: " .. savedText, filePath)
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
    local mod = parts[i]:lower()
    if mod == "opt" then mod = "alt" end
    table.insert(mods, mod)
  end
  return { mods = mods, key = key }
end

bindHotkey(hotkeyMods, hotkeyKey)
notify("Japanese Capture", "Loaded. Press Option+W to save selected text.")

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
