-- Omarchy Hyprland integration for KakaoTalk (Bottles / Soda / Wine + Fcitx5).
-- Source of truth: https://github.com/minpeter/omarchy-kakaotalk
-- Installed to ~/.config/hypr/kakaotalk.lua and loaded from hyprland.lua via:
--   require("hypr.kakaotalk")

-- 1. Hide Wine's empty desktop shell window (explorer.exe under system Wine,
--    steam_proton under Soda).
o.window({
  class = "^(explorer\\.exe|steam_proton)$",
  title = "^$",
  xwayland = true,
  float = true,
}, {
  tag = "-default-opacity",
  opacity = "0 0",
  border_size = 0,
  no_shadow = true,
  no_focus = true,
})

-- 2. Float KakaoTalk's short-lived helper/popup windows without stealing focus.
--    Match by title (not class) so Omarchy's o.floating_apps does not exclude
--    all steam_proton windows from floating-workspace placement rules.
o.window({
  title = "^KakaoTalkUI$",
  xwayland = true,
}, {
  float = true,
  no_initial_focus = true,
})

-- 3. Keep Fcitx5's XWayland XIM preedit/candidate popup from ever tiling or
--    stealing focus (which otherwise causes tiled KakaoTalk windows to jump on
--    every Hangul keystroke).
o.window({
  class = "^fcitx$",
  title = "^Fcitx5 Input Window$",
  xwayland = true,
}, {
  float = true,
  no_focus = true,
  no_initial_focus = true,
  no_anim = true,
  border_size = 0,
  no_shadow = true,
})

-- 4. Close KakaoTalk windows via Alt+F4 on Super+W and floating hyprbars "×".
--    KakaoTalkUI (Qt6 under Wine/Soda) drops WS_SYSMENU on chat windows and
--    ignores X11 WM_DELETE_WINDOW, whereas Alt+F4 closes both chat and main
--    windows cleanly. Wine only sets VK_MENU on an actual Alt_L key event.
local function is_kakaotalk_window(window)
  if not window then
    return false
  end
  if window.class ~= "steam_proton" and window.class ~= "kakaotalkui.exe" then
    return false
  end
  if window.pid and window.pid > 0 then
    local f = io.open("/proc/" .. tostring(window.pid) .. "/cmdline", "r")
    if f then
      local cmd = f:read("*a") or ""
      f:close()
      return cmd:find("KakaoTalkUI%.exe") ~= nil
    end
  end
  return false
end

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
  end, { timeout = 50, type = "oneshot" })
end

o.rebind("SUPER + W", "Close window", function()
  local window = hl.get_active_window()
  if is_kakaotalk_window(window) then
    send_kakaotalk_alt_f4(true)
  else
    hl.dispatch(default_window_close())
  end
end)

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
