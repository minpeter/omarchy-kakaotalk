#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALL_SH="$ROOT/install.sh"
SETUP_BOTTLE_SH="$ROOT/setup-bottle.sh"
DOCTOR_SH="$ROOT/doctor.sh"

TMP_DIRS=()
cleanup() {
  local d
  for d in "${TMP_DIRS[@]}"; do
    [[ -d "$d" ]] && rm -rf "$d"
  done
}
trap cleanup EXIT

mktemp_dir() {
  local d
  d="$(mktemp -d "${TMPDIR:-/tmp}/omarchy-kakaotalk-test.XXXXXX")"
  TMP_DIRS+=("$d")
  printf '%s\n' "$d"
}

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }
assert_file_exists() { [[ -f "$1" ]] || fail "missing file: $1"; }
assert_executable() { [[ -x "$1" ]] || fail "not executable: $1"; }
assert_file_equals() { cmp -s "$1" "$2" || fail "files differ: $1 vs $2"; }
assert_contains() { grep -F -- "$1" "$2" >/dev/null || fail "$2 missing: $1"; }
assert_count() {
  local actual
  actual="$(grep -Fc -- "$1" "$2" || true)"
  [[ "$actual" -eq "$3" ]] || fail "$2: expected $3 of '$1', got $actual"
}

test_fresh_install_and_idempotency() {
  local home
  home="$(mktemp_dir)"
  mkdir -p "$home/.config/hypr"
  cat >"$home/.config/hypr/hyprland.lua" <<'EOF'
require("default.hypr.omarchy")
require("hypr.bindings")
require("hypr.windows")
require("default.hypr.toggles")
EOF

  bash "$INSTALL_SH" --home "$home" --skip-reload

  assert_file_exists "$home/.config/hypr/kakaotalk.lua"
  assert_file_equals "$ROOT/hypr/kakaotalk.lua" "$home/.config/hypr/kakaotalk.lua"
  assert_file_exists "$home/.local/bin/omarchy-kakaotalk"
  assert_executable "$home/.local/bin/omarchy-kakaotalk"
  assert_file_equals "$ROOT/bin/omarchy-kakaotalk" "$home/.local/bin/omarchy-kakaotalk"
  assert_file_exists "$home/.local/bin/omarchy-kakaotalk-clip-bridge"
  assert_executable "$home/.local/bin/omarchy-kakaotalk-clip-bridge"
  assert_file_equals "$ROOT/bin/omarchy-kakaotalk-clip-bridge" "$home/.local/bin/omarchy-kakaotalk-clip-bridge"
  assert_file_exists "$home/.local/bin/omarchy-kakaotalk-doctor"
  assert_executable "$home/.local/bin/omarchy-kakaotalk-doctor"
  assert_file_equals "$ROOT/doctor.sh" "$home/.local/bin/omarchy-kakaotalk-doctor"
  assert_count 'require("hypr.kakaotalk")' "$home/.config/hypr/hyprland.lua" 1
  assert_file_exists "$home/.config/fcitx5/conf/xim.conf"
  assert_contains 'UseOnTheSpot=True' "$home/.config/fcitx5/conf/xim.conf"

  # Ensure require("hypr.kakaotalk") is inserted before default.hypr.toggles.
  local k_line t_line
  k_line="$(grep -nF 'require("hypr.kakaotalk")' "$home/.config/hypr/hyprland.lua" | cut -d: -f1)"
  t_line="$(grep -nF 'require("default.hypr.toggles")' "$home/.config/hypr/hyprland.lua" | cut -d: -f1)"
  (( k_line < t_line )) || fail "hypr.kakaotalk should load before default.hypr.toggles"

  # Rerun must be idempotent.
  local before
  before="$(cat "$home/.config/hypr/hyprland.lua")"
  bash "$INSTALL_SH" --home "$home" --skip-reload
  [[ "$(cat "$home/.config/hypr/hyprland.lua")" == "$before" ]] || fail "hyprland.lua changed on rerun"
  assert_count 'UseOnTheSpot=True' "$home/.config/fcitx5/conf/xim.conf" 1

  pass "fresh install and idempotency"
}

test_existing_xim_and_symlinks() {
  local home
  home="$(mktemp_dir)"
  mkdir -p "$home/.config/hypr" "$home/.config/fcitx5/conf"

  printf 'require("hypr.autostart")\n' >"$home/real-hyprland.lua"
  chmod 640 "$home/real-hyprland.lua"
  ln -s "$home/real-hyprland.lua" "$home/.config/hypr/hyprland.lua"

  cat >"$home/real-xim.conf" <<'EOF'
# Custom comment
UseOnTheSpot=False
ExtraOption=1
EOF
  chmod 640 "$home/real-xim.conf"
  ln -s "$home/real-xim.conf" "$home/.config/fcitx5/conf/xim.conf"

  bash "$INSTALL_SH" --home "$home" --skip-reload

  [[ -L "$home/.config/hypr/hyprland.lua" ]] || fail "hyprland.lua symlink was replaced"
  [[ -L "$home/.config/fcitx5/conf/xim.conf" ]] || fail "xim.conf symlink was replaced"
  assert_contains 'require("hypr.kakaotalk")' "$home/real-hyprland.lua"
  assert_contains '# Custom comment' "$home/real-xim.conf"
  assert_contains 'UseOnTheSpot=True' "$home/real-xim.conf"
  assert_contains 'ExtraOption=1' "$home/real-xim.conf"
  assert_count 'UseOnTheSpot=' "$home/real-xim.conf" 1
  [[ "$(stat -c '%a' "$home/real-hyprland.lua")" == "640" ]] || fail "hyprland.lua mode changed"
  [[ "$(stat -c '%a' "$home/real-xim.conf")" == "640" ]] || fail "xim.conf mode changed"

  pass "existing xim.conf merge and symlink preservation"
}

test_reload_only_restarts_fcitx5_when_xim_changes() {
  local home bin log
  home="$(mktemp_dir)"
  bin="$(mktemp_dir)"
  log="$home/calls.log"
  : >"$log"

  cat >"$bin/hyprctl" <<EOF
#!/usr/bin/env bash
printf 'hyprctl %s\n' "\$*" >>"$log"
EOF
  cat >"$bin/systemctl" <<EOF
#!/usr/bin/env bash
printf 'systemctl %s\n' "\$*" >>"$log"
exit 0
EOF
  chmod +x "$bin/hyprctl" "$bin/systemctl"

  PATH="$bin:$PATH" bash "$INSTALL_SH" --home "$home"
  assert_count 'hyprctl reload' "$log" 1
  assert_count 'systemctl --user restart omarchy-fcitx5.service' "$log" 1

  # Second run: xim.conf unchanged, so fcitx5 should not be restarted again.
  PATH="$bin:$PATH" bash "$INSTALL_SH" --home "$home"
  assert_count 'hyprctl reload' "$log" 2
  assert_count 'systemctl --user restart omarchy-fcitx5.service' "$log" 1

  pass "reload restarts fcitx5 only when xim.conf changes"
}

test_setup_bottle_options_and_passthrough() {
  local home out
  home="$(mktemp_dir)"

  out="$(bash "$SETUP_BOTTLE_SH" --home "$home" --font-weight regular --dry-run)"
  grep -F 'font_family: Noto Sans CJK KR DemiLight' <<<"$out" >/dev/null || fail "regular weight mapping wrong"

  out="$(bash "$SETUP_BOTTLE_SH" --home "$home" --font-weight medium --dry-run)"
  grep -F 'font_family: Noto Sans CJK KR Medium' <<<"$out" >/dev/null || fail "medium weight mapping wrong"

  out="$(bash "$SETUP_BOTTLE_SH" --home "$home" --font-weight bold --dpi 134 --dry-run)"
  grep -F 'font_family: Noto Sans CJK KR Black' <<<"$out" >/dev/null || fail "bold weight mapping wrong"
  grep -F 'dpi: 134' <<<"$out" >/dev/null || fail "dpi option wrong"

  out="$(bash "$SETUP_BOTTLE_SH" --home "$home" --font-family 'Pretendard Bold' --dry-run)"
  grep -F 'font_family: Pretendard Bold' <<<"$out" >/dev/null || fail "custom font-family override wrong"

  out="$(bash "$SETUP_BOTTLE_SH" --home "$home" --update-runner --runner-channel stable --renderer gdi --prune --dry-run)"
  grep -F 'runner_channel: stable' <<<"$out" >/dev/null || fail "runner_channel option wrong"
  grep -F 'renderer: gdi (gdi)' <<<"$out" >/dev/null || fail "renderer option wrong"
  grep -F 'update_runner: 1' <<<"$out" >/dev/null || fail "update_runner option wrong"
  grep -F 'prune_cache: 1' <<<"$out" >/dev/null || fail "prune_cache option wrong"
  grep -F 'prune_runners: 1' <<<"$out" >/dev/null || fail "prune_runners option wrong"

  if bash "$SETUP_BOTTLE_SH" --home "$home" --font-weight invalid --dry-run 2>/dev/null; then
    fail "invalid --font-weight should fail"
  fi
  if bash "$SETUP_BOTTLE_SH" --home "$home" --runner-channel nightly --dry-run 2>/dev/null; then
    fail "invalid --runner-channel should fail"
  fi
  if bash "$SETUP_BOTTLE_SH" --home "$home" --renderer vulkan --dry-run 2>/dev/null; then
    fail "invalid --renderer should fail"
  fi

  out="$(bash "$INSTALL_SH" --home "$home" --skip-reload --setup-bottle --font-weight bold --runner-channel experimental --dry-run)"
  grep -F 'font_family: Noto Sans CJK KR Black' <<<"$out" >/dev/null || fail "install.sh --setup-bottle passthrough failed"
  grep -F 'runner_channel: experimental' <<<"$out" >/dev/null || fail "install.sh --runner-channel passthrough failed"

  pass "setup-bottle options (font, dpi, runner channel, update, prune) and install.sh passthrough"
}

test_hypr_module_covers_windows_and_shortcuts() {
  assert_contains 'special:kakaotalk-wine-shell' "$ROOT/hypr/kakaotalk.lua"
  assert_contains 'follow = false' "$ROOT/hypr/kakaotalk.lua"
  assert_contains 'KakaoTalk%.exe' "$ROOT/hypr/kakaotalk.lua"
  assert_contains 'KakaoTalkUI%.exe' "$ROOT/hypr/kakaotalk.lua"
  assert_contains 'SUPER + W' "$ROOT/hypr/kakaotalk.lua"
  assert_contains 'SUPER + Q' "$ROOT/hypr/kakaotalk.lua"
  assert_contains 'tag = "-game"' "$ROOT/hypr/kakaotalk.lua"
  assert_contains 'no_blur = true' "$ROOT/hypr/kakaotalk.lua"
  assert_contains 'no_anim = true' "$ROOT/hypr/kakaotalk.lua"
  assert_contains '["hyprbars:no_bar"] = true' "$ROOT/hypr/kakaotalk.lua"
  assert_contains 'class = "^fcitx$"' "$ROOT/hypr/kakaotalk.lua"
  assert_contains 'maybe_reposition_fcitx_popup' "$ROOT/hypr/kakaotalk.lua"
  assert_contains 'omarchy-kakaotalk-clip-bridge' "$ROOT/hypr/kakaotalk.lua"
  assert_contains 'title = "^$"' "$ROOT/hypr/kakaotalk.lua"

  pass "hypr/kakaotalk.lua covers Wine shell isolation, both executables, and Omarchy bindings"
}

test_launcher_and_bottle_optimizations() {
  local mod
  for mod in 'winebth.sys=' 'winebus.sys=' 'winehid.sys=' 'wineusb.sys=' 'tabtip.exe='; do
    assert_contains "$mod" "$ROOT/bin/omarchy-kakaotalk"
    assert_contains "$mod" "$ROOT/setup-bottle.sh"
  done
  assert_contains 'WINEDEBUG' "$ROOT/bin/omarchy-kakaotalk"
  assert_contains 'index.yml' "$ROOT/setup-bottle.sh"
  assert_contains 'md5sum' "$ROOT/setup-bottle.sh"
  assert_contains '--reflink=auto' "$ROOT/setup-bottle.sh"

  # Ensure critical NLM/networking modules are never disabled.
  if grep -qE '(nsiproxy|netprofm|ndis)[^a-zA-Z]*=' "$ROOT/bin/omarchy-kakaotalk"; then
    fail "bin/omarchy-kakaotalk must not disable nsiproxy/netprofm/ndis"
  fi

  pass "launcher and setup-bottle memory/driver optimizations preserve NLM"
}

test_doctor_checks_bottle_and_nlm() {
  local home bottle runner
  home="$(mktemp_dir)"
  mkdir -p "$home/.config/hypr"
  printf 'require("hypr.windows")\n' >"$home/.config/hypr/hyprland.lua"
  bash "$INSTALL_SH" --home "$home" --skip-reload

  bottle="$home/.local/share/bottles/bottles/KakaoTalk"
  runner="$home/.local/share/bottles/runners/soda-11.0-39-experimental"
  mkdir -p "$bottle/drive_c/windows/Fonts" "$runner/bin" "$runner/lib/wine/i386-windows"
  printf 'ttf' >"$bottle/drive_c/windows/Fonts/NotoEmoji-Regular.ttf"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$runner/bin/wine"
  chmod +x "$runner/bin/wine"
  for dll in netprofm.dll nsi.dll iphlpapi.dll secur32.dll schannel.dll; do
    : >"$runner/lib/wine/i386-windows/$dll"
  done

  cat >"$bottle/bottle.yml" <<'EOF'
Runner: soda-11.0-39-experimental
Parameters:
  wayland: false
  renderer: gl
DLL_Overrides:
  winebth.sys: ''
  winebus.sys: ''
  winehid.sys: ''
  wineusb.sys: ''
  tabtip.exe: ''
Inherited_Environment_Variables:
  - XMODIFIERS
EOF

  cat >"$bottle/system.reg" <<'EOF'
[Software\\Classes\\CLSID\\{DCB00C01-570F-4A9B-8D69-199FDBA5723B}\\InprocServer32]
@="C:\\windows\\system32\\netprofm.dll"

[System\\ControlSet001\\Services\\nsiproxy]
"Start"=dword:00000002

[System\\ControlSet001\\Services\\NDIS]
"Start"=dword:00000002
EOF

  cat >"$bottle/user.reg" <<'EOF'
[Software\\Wine\\Fonts\\Replacements]
"Arial"="Noto Sans CJK KR Medium"
EOF

  local out
  out="$(HYPRLAND_INSTANCE_SIGNATURE='' "$home/.local/bin/omarchy-kakaotalk" --doctor --home "$home")"
  grep -F 'NLM COM class CLSID_NetworkListManager -> netprofm.dll registered' <<<"$out" >/dev/null || fail "doctor missed NLM COM check"
  grep -F 'Kernel network services (nsiproxy, NDIS) enabled' <<<"$out" >/dev/null || fail "doctor missed nsiproxy check"
  grep -F '0 failures' <<<"$out" >/dev/null || fail "healthy mock bottle should pass doctor"

  # Breaking nsiproxy (Start=4) must fail doctor.
  sed -i 's/"Start"=dword:00000002/"Start"=dword:00000004/' "$bottle/system.reg"
  if HYPRLAND_INSTANCE_SIGNATURE='' bash "$DOCTOR_SH" --home "$home" >/dev/null 2>&1; then
    fail "doctor should fail when nsiproxy/NDIS is disabled"
  fi

  pass "doctor.sh verifies Hyprland, Fcitx5, Bottle optimizations, and NLM"
}

test_niri_and_vanilla_hyprland_install() {
  local home_niri home_hypr
  home_niri="$(mktemp_dir)"
  mkdir -p "$home_niri/.config/niri"
  printf 'layout {\n    gaps 8\n}\n' >"$home_niri/.config/niri/config.kdl"

  bash "$INSTALL_SH" --home "$home_niri" --skip-reload
  assert_file_exists "$home_niri/.config/niri/kakaotalk.kdl"
  assert_file_equals "$ROOT/niri/kakaotalk.kdl" "$home_niri/.config/niri/kakaotalk.kdl"
  assert_count 'include "kakaotalk.kdl"' "$home_niri/.config/niri/config.kdl" 1
  assert_file_exists "$home_niri/.config/fcitx5/conf/xim.conf"

  # Idempotent rerun for Niri.
  bash "$INSTALL_SH" --home "$home_niri" --skip-reload
  assert_count 'include "kakaotalk.kdl"' "$home_niri/.config/niri/config.kdl" 1

  # Vanilla Hyprland (hyprland.conf without hyprland.lua).
  home_hypr="$(mktemp_dir)"
  mkdir -p "$home_hypr/.config/hypr"
  printf 'monitor=,preferred,auto,1\n' >"$home_hypr/.config/hypr/hyprland.conf"

  bash "$INSTALL_SH" --home "$home_hypr" --skip-reload
  assert_file_exists "$home_hypr/.config/hypr/kakaotalk.conf"
  assert_file_equals "$ROOT/hypr/kakaotalk.conf" "$home_hypr/.config/hypr/kakaotalk.conf"
  assert_count 'source = ~/.config/hypr/kakaotalk.conf' "$home_hypr/.config/hypr/hyprland.conf" 1

  # Idempotent rerun for Vanilla Hyprland.
  bash "$INSTALL_SH" --home "$home_hypr" --skip-reload
  assert_count 'source = ~/.config/hypr/kakaotalk.conf' "$home_hypr/.config/hypr/hyprland.conf" 1

  pass "Niri and vanilla Hyprland auto-detection and idempotency"
}

test_standalone_backend_and_pkgbuild() {
  local home prefix runner out
  home="$(mktemp_dir)"

  # Clean home defaults to standalone backend (zero Bottles needed).
  out="$(bash "$SETUP_BOTTLE_SH" --home "$home" --dry-run)"
  grep -F 'backend: standalone (auto)' <<<"$out" >/dev/null || fail "clean home should default to standalone backend"

  # Mock standalone prefix + Niri passes doctor with 0 failures.
  mkdir -p "$home/.config/niri"
  printf 'layout {}\n' >"$home/.config/niri/config.kdl"
  bash "$INSTALL_SH" --home "$home" --skip-reload

  prefix="$home/.local/share/omarchy-kakaotalk/prefixes/KakaoTalk"
  runner="$home/.local/share/omarchy-kakaotalk/runners/soda-11.0-10"
  mkdir -p "$prefix/drive_c/windows/Fonts" "$runner/bin" "$runner/lib/wine/i386-windows"
  printf 'RUNNER="soda-11.0-10"\nRENDERER="gl"\nFONT="Noto Sans CJK KR Medium"\n' >"$prefix/prefix.env"
  printf 'ttf' >"$prefix/drive_c/windows/Fonts/NotoEmoji-Regular.ttf"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$runner/bin/wine"
  chmod +x "$runner/bin/wine"
  for dll in netprofm.dll nsi.dll iphlpapi.dll secur32.dll schannel.dll; do
    : >"$runner/lib/wine/i386-windows/$dll"
  done
  cat >"$prefix/system.reg" <<'EOF'
[Software\\Classes\\CLSID\\{DCB00C01-570F-4A9B-8D69-199FDBA5723B}\\InprocServer32]
@="C:\\windows\\system32\\netprofm.dll"

[System\\ControlSet001\\Services\\nsiproxy]
"Start"=dword:00000002

[System\\ControlSet001\\Services\\NDIS]
"Start"=dword:00000002
EOF
  cat >"$prefix/user.reg" <<'EOF'
[Software\\Wine\\Fonts\\Replacements]
"Arial"="Noto Sans CJK KR Medium"
EOF

  out="$(HYPRLAND_INSTANCE_SIGNATURE='' NIRI_SOCKET='' "$home/.local/bin/omarchy-kakaotalk" --doctor --home "$home")"
  grep -F 'backend=standalone' <<<"$out" >/dev/null || fail "doctor did not detect standalone backend"
  grep -F 'niri/kakaotalk.kdl installed' <<<"$out" >/dev/null || fail "doctor missed niri config check"
  grep -F '0 failures' <<<"$out" >/dev/null || fail "healthy mock standalone+niri setup should pass doctor"

  # Validate PKGBUILD, LICENSE, and clip-bridge multi-compositor support.
  assert_file_exists "$ROOT/LICENSE"
  assert_contains 'MIT License' "$ROOT/LICENSE"
  assert_file_exists "$ROOT/PKGBUILD"
  bash -n "$ROOT/PKGBUILD" || fail "PKGBUILD syntax error"
  bash -n "$ROOT/omarchy-kakaotalk.install" || fail "omarchy-kakaotalk.install syntax error"
  assert_contains 'NIRI_SOCKET' "$ROOT/bin/omarchy-kakaotalk-clip-bridge"
  assert_contains 'SWAYSOCK' "$ROOT/bin/omarchy-kakaotalk-clip-bridge"

  pass "standalone backend, Niri doctor, PKGBUILD syntax, and multi-compositor clip-bridge"
}

test_fresh_install_and_idempotency
test_existing_xim_and_symlinks
test_reload_only_restarts_fcitx5_when_xim_changes
test_setup_bottle_options_and_passthrough
test_hypr_module_covers_windows_and_shortcuts
test_launcher_and_bottle_optimizations
test_doctor_checks_bottle_and_nlm
test_niri_and_vanilla_hyprland_install
test_standalone_backend_and_pkgbuild
