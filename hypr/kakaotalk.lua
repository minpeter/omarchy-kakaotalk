-- Omarchy Hyprland integration for KakaoTalk (Bottles / Soda / Wine + Fcitx5).
-- Source of truth: https://github.com/minpeter/omarchy-kakaotalk
-- Installed to ~/.config/hypr/kakaotalk.lua and loaded from hyprland.lua via:
--   require("hypr.kakaotalk")
--
-- Supports both Win32 (KakaoTalk.exe) and Qt6 (KakaoTalkUI.exe) clients under
-- Soda (steam_proton) or system Wine, across all Omarchy workspace modes
-- (dwindle/tiling, scrolling, and floating).

local function read_cmdline(pid)
  if not pid or pid <= 0 then
    return ""
  end
  local f = io.open("/proc/" .. tostring(pid) .. "/cmdline", "r")
  if not f then
    return ""
  end
  local cmd = f:read("*a") or ""
  f:close()
  return cmd
end

local function is_wine_desktop_shell(window)
  if not window or not window.xwayland then
    return false
  end
  if window.class ~= "explorer.exe" and window.class ~= "steam_proton" then
    return false
  end
  if (window.title or "") ~= "" then
    return false
  end
  return read_cmdline(window.pid):find("explorer%.exe") ~= nil
end

local function is_kakaotalk_window(window)
  if not window then
    return false
  end
  if window.class ~= "steam_proton"
    and window.class ~= "kakaotalkui.exe"
    and window.class ~= "kakaotalk.exe" then
    return false
  end
  local cmd = read_cmdline(window.pid)
  return cmd:find("KakaoTalkUI%.exe") ~= nil or cmd:find("KakaoTalk%.exe") ~= nil
end

local function window_width(window)
  local sz = window and window.size
  if not sz then
    return 0
  end
  return sz[1] or sz.x or sz.width or 0
end

local function window_height(window)
  local sz = window and window.size
  if not sz then
    return 0
  end
  return sz[2] or sz.y or sz.height or 0
end

local function window_x(window)
  local at = window and window.at
  if not at then
    return nil
  end
  return at[1] or at.x
end

local function window_y(window)
  local at = window and window.at
  if not at then
    return nil
  end
  return at[2] or at.y
end

local function is_kakaotalk_tooltip(window)
  if not is_kakaotalk_window(window) then
    return false
  end
  if (window.title or "") ~= "" or not window.floating then
    return false
  end
  local w = window_width(window)
  local h = window_height(window)
  local x = window_x(window)
  -- Match narrow hover tooltips (e.g. 48x22 gear label) and bottom-left promo
  -- balloons (e.g. 156x44 at x<=100), without catching 1-item right-click
  -- context menus (e.g. Select All) opened inside chatrooms.
  if h > 0 and h <= 28 and w > 0 and w <= 120 then
    return true
  end
  if h > 0 and h <= 48 and w > 0 and w <= 165 and x and x <= 100 then
    return true
  end
  return false
end

local function get_window_monitor_bounds(window)
  local monitors = hl.get_monitors() or {}
  local wx = window_x(window) or 0
  local wy = window_y(window) or 0
  local fallback = nil

  for _, m in ipairs(monitors) do
    local scale = (m.scale and m.scale > 0) and m.scale or 1
    local mx = m.x or 0
    local my = m.y or 0
    local mw = math.floor((m.width or 0) / scale)
    local mh = math.floor((m.height or 0) / scale)
    if mw > 0 and mh > 0 then
      local bounds = { x = mx, y = my, w = mw, h = mh }
      if not fallback or m.focused then
        fallback = bounds
      end
      if wx >= mx and wx < mx + mw and wy >= my and wy < my + mh then
        return bounds
      end
    end
  end
  return fallback
end

local last_focused_address = nil
local clip_bridge_bin = (os.getenv("HOME") or "") .. "/.local/bin/omarchy-kakaotalk-clip-bridge"

local function maybe_reposition_fcitx_popup(window)
  if not window or not window.address or not window.xwayland or window.class ~= "fcitx" then
    return
  end
  local active = hl.get_active_window()
  if not is_kakaotalk_window(active) then
    return
  end
  local ax, ay = window_x(active), window_y(active)
  local aw, ah = window_width(active), window_height(active)
  local fx, fy = window_x(window), window_y(window)
  local fw, fh = window_width(window), window_height(window)
  if not ax or not ay or not fx or not fy or aw <= 0 or ah <= 0 then
    return
  end
  -- Wine XIM with UseOnTheSpot=True reports (0, 0) as the spot location on IM
  -- toggles, causing Fcitx5's en/한 badge to cover the top-left corner/avatar.
  -- On main KakaoTalk (search bar near top, ad banner at bottom), place cleanly
  -- beside the top header; on chatrooms/dialogs, place right above the input box.
  if math.abs(fx - ax) <= 32 and math.abs(fy - ay) <= 48 then
    local target_x, target_y
    if (active.title or "") == "KakaoTalk" then
      target_x = ax + 86
      target_y = ay + 48
    else
      target_x = ax + 14
      target_y = math.max(ay + 40, ay + ah - math.max(fh, 44) - 112)
    end
    hl.dispatch(hl.dsp.window.move({
      x = target_x,
      y = target_y,
      exact = true,
      window = "address:" .. window.address,
    }))
  end
end

local function tag_window(window, is_new)
  if not window or not window.address then
    return
  end
  local target = "address:" .. window.address

  if is_wine_desktop_shell(window) then
    -- Isolate Wine's empty desktop shell window to a silent special workspace so
    -- Omarchy's floating workspace opacity override can never make it reappear.
    hl.dispatch(hl.dsp.window.tag({ tag = "+kakaotalk-wine-shell", window = target }))
    hl.dispatch(hl.dsp.window.move({
      workspace = "special:kakaotalk-wine-shell",
      window = target,
      follow = false,
    }))
    return
  end

  if is_new and window.class == "fcitx" and window.xwayland then
    maybe_reposition_fcitx_popup(window)
    return
  end

  if not is_kakaotalk_window(window) then
    return
  end

  hl.dispatch(hl.dsp.window.tag({ tag = "+kakaotalk-app", window = target }))

  if (window.title or "") == "" then
    hl.dispatch(hl.dsp.window.tag({ tag = "+kakaotalk-popup", window = target }))
    if is_kakaotalk_tooltip(window) then
      hl.dispatch(hl.dsp.window.tag({ tag = "+kakaotalk-tooltip", window = target }))
      if is_new and last_focused_address and last_focused_address ~= window.address then
        local active = hl.get_active_window()
        if active and active.address == window.address then
          hl.dispatch(hl.dsp.focus({ window = "address:" .. last_focused_address }))
        end
      end
    elseif is_new and window.floating then
      local w = window_width(window)
      local h = window_height(window)
      local x = window_x(window)
      local y = window_y(window)
      local mon = get_window_monitor_bounds(window)
      local new_x, new_y = x, y

      -- Wine places untitled Settings dialogs (e.g. 510x640) flush at x=0.
      if mon and x and y and w >= 450 and h >= 500 and x <= mon.x + 8 then
        new_x = mon.x + 120
        new_y = math.max(y, mon.y + 64)
      end

      -- Keep popups (e.g. Tag bubble bar, menus) inside monitor right/bottom edges.
      if mon and new_x and new_y and w > 0 and h > 0 then
        if new_x + w > mon.x + mon.w - 4 then
          new_x = math.max(mon.x + 8, mon.x + mon.w - w - 8)
        end
        if new_y + h > mon.y + mon.h - 4 then
          new_y = math.max(mon.y + 44, mon.y + mon.h - h - 8)
        end
      end

      if new_x and new_y and (new_x ~= x or new_y ~= y) then
        hl.dispatch(hl.dsp.window.move({
          x = new_x,
          y = new_y,
          exact = true,
          window = target,
        }))
      end
    end
  elseif is_new and window.floating then
    -- If a floating titled KakaoTalk window (e.g. a chatroom) opens too high,
    -- its 28px Omarchy floating titlebar would tuck under the top bar.
    local x = window_x(window) or 0
    local y = window_y(window)
    if y and y < 58 then
      hl.dispatch(hl.dsp.window.move({
        x = x,
        y = 64,
        exact = true,
        window = target,
      }))
    end
  end
end

-- 1. Hide ONLY Wine's empty desktop shell window (explorer.exe /desktop), never
--    KakaoTalk's own untitled popups (QR login, Settings, context menus, emoji).
o.window({
  tag = "kakaotalk-wine-shell",
}, {
  tag = "-default-opacity",
  opacity = "0.0 override 0.0 override",
  border_size = 0,
  no_shadow = true,
  no_focus = true,
  no_initial_focus = true,
  ["hyprbars:no_bar"] = true,
})

-- 2. Remove Omarchy's global steam_proton "game" tag from KakaoTalk windows so
--    laptop touchpad palm rejection (disable_while_typing) stays active while typing,
--    and keep KakaoTalk opaque without compositor backdrop blur overhead on keystrokes.
o.window({
  tag = "kakaotalk-app",
}, {
  tag = "-game",
  no_blur = true,
  opacity = "1.0 override 1.0 override",
})

-- 3. Keep untitled XWayland popups/dialogs floating at their native size so
--    Omarchy's floating-workspace open rule (size = 64% x 68%) never stretches
--    fixed-size KakaoTalk dialogs (Settings, Chat Room Settings, Profile,
--    Emoticon picker, Clipped Image, confirmations) into oversized rectangles.
o.window({
  title = "^$",
  xwayland = true,
}, {
  float = true,
})

-- 4. Suppress Omarchy floating titlebars and compositor open/close animations on
--    KakaoTalk's untitled popups, menus, dialogs, QR login, Settings, and emoticon
--    picker so they appear instantaneously without fade/blur lag.
o.window({
  tag = "kakaotalk-popup",
}, {
  no_anim = true,
  no_blur = true,
  no_shadow = true,
  ["hyprbars:no_bar"] = true,
})

-- 4. Keep tiny hover tooltips and promo balloons from stealing focus or showing
--    borders/shadows.
o.window({
  tag = "kakaotalk-tooltip",
}, {
  no_focus = true,
  no_initial_focus = true,
  border_size = 0,
  no_shadow = true,
  no_anim = true,
  ["hyprbars:no_bar"] = true,
})

-- 5. Float KakaoTalkUI (Qt6) short-lived helper/popup windows without stealing
--    focus. Match by title (not class) so Omarchy's o.floating_apps does not
--    exclude all steam_proton windows from floating-workspace placement rules.
o.window({
  title = "^KakaoTalkUI$",
  xwayland = true,
}, {
  float = true,
  no_initial_focus = true,
  ["hyprbars:no_bar"] = true,
})

-- 6. Keep ALL Fcitx5 XWayland popups (preedit, candidate, IM switch indicator)
--    floating and non-focusing so KakaoTalk windows never jump or lose focus on
--    Hangul typing or IM toggling.
o.window({
  class = "^fcitx$",
  xwayland = true,
}, {
  float = true,
  no_focus = true,
  no_initial_focus = true,
  no_anim = true,
  border_size = 0,
  no_shadow = true,
  ["hyprbars:no_bar"] = true,
})

hl.on("window.active", function(window)
  if window and window.address and not is_kakaotalk_tooltip(window) and not is_wine_desktop_shell(window) then
    last_focused_address = window.address
    if is_kakaotalk_window(window) and clip_bridge_bin ~= "/.local/bin/omarchy-kakaotalk-clip-bridge" then
      -- Convert Wayland PNG-only screenshots/images to BMP on focus so Ctrl+V
      -- works directly in KakaoTalk without a background polling daemon.
      hl.dispatch(hl.dsp.exec_cmd(clip_bridge_bin))
    end
  end
end)

hl.on("window.open", function(window)
  tag_window(window, true)
end)

for _, window in ipairs(hl.get_windows()) do
  tag_window(window, false)
end

-- 7. Close KakaoTalk windows via Alt+F4 on Super+W, Super+Q, and floating
--    hyprbars "×". Wine only sets VK_MENU on an actual Alt_L key event, and
--    KakaoTalk ignores X11 WM_DELETE_WINDOW on chat/main windows.
local default_window_close = hl.dsp.window.close

local function send_kakaotalk_alt_f4(clear_super)
  if clear_super then
    hl.dispatch(hl.dsp.send_key_state({ mods = "", key = "Super_L", state = "up" }))
  end
  hl.dispatch(hl.dsp.send_key_state({ mods = "", key = "Alt_L", state = "down" }))
  hl.dispatch(hl.dsp.send_key_state({ mods = "ALT", key = "F4", state = "down" }))
  hl.timer(function()
    hl.dispatch(hl.dsp.send_key_state({ mods = "ALT", key = "F4", state = "up" }))
    hl.dispatch(hl.dsp.send_key_state({ mods = "", key = "Alt_L", state = "up" }))
  end, { timeout = 20, type = "oneshot" })
end

local function close_active_window()
  local window = hl.get_active_window()
  if is_kakaotalk_window(window) then
    send_kakaotalk_alt_f4(true)
  else
    hl.dispatch(default_window_close())
  end
end

o.rebind("SUPER + W", "Close window", close_active_window)
o.rebind("SUPER + Q", "Close window", close_active_window)

-- Handle Omarchy's floating titlebar (hyprbars) "×" button, which runs:
--   hyprctl dispatch 'hl.dsp.window.close({ window = "address:%WINDOW%" })'
hl.dsp.window.close = function(opts)
  if opts and opts.window then
    local target = hl.get_window(opts.window)
    if is_kakaotalk_window(target) then
      local active = hl.get_active_window()
      if not active or active.address ~= target.address then
        hl.dispatch(hl.dsp.focus({ window = "address:" .. target.address }))
        hl.timer(function()
          send_kakaotalk_alt_f4(false)
        end, { timeout = 30, type = "oneshot" })
      else
        send_kakaotalk_alt_f4(false)
      end
      return hl.dsp.no_op()
    end
  end
  return default_window_close(opts)
end
