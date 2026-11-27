#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALL_SH="$ROOT/install.sh"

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

test_fresh_install_and_idempotency
test_existing_xim_and_symlinks
test_reload_only_restarts_fcitx5_when_xim_changes
