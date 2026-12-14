#!/usr/bin/env bash
set -euo pipefail

HOME_DIR="$HOME"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKIP_RELOAD=0
SETUP_BOTTLE=0
BOTTLE_ARGS=()

usage() {
  cat >&2 <<'EOF'
usage: install.sh [--home DIR] [--skip-reload] [--setup-bottle [setup-bottle.sh args...]]

Installs Omarchy host integration for KakaoTalk:
  - ~/.config/hypr/kakaotalk.lua + require("hypr.kakaotalk") in hyprland.lua
  - ~/.config/fcitx5/conf/xim.conf (UseOnTheSpot=True)
  - ~/.local/bin/omarchy-kakaotalk launcher

Pass --setup-bottle to also run setup-bottle.sh (all following flags are forwarded,
e.g. --font-weight regular|medium|bold, --dpi 134, --install-kakaotalk).
EOF
  exit 2
}

require_value() {
  [[ $# -ge 2 && -n "$2" ]] || usage
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --home)
      require_value "$@"
      HOME_DIR="$2"
      shift 2
      ;;
    --skip-reload)
      SKIP_RELOAD=1
      shift
      ;;
    --setup-bottle)
      SETUP_BOTTLE=1
      shift
      BOTTLE_ARGS=("$@")
      break
      ;;
    -h|--help)
      usage
      ;;
    *)
      usage
      ;;
  esac
done

[[ "$HOME_DIR" == /* && -d "$HOME_DIR" ]] || {
  echo "error: home must be an existing absolute directory" >&2
  exit 2
}

resolve_regular_file_target() {
  local path="$1"
  local target

  if [[ -L "$path" && ! -e "$path" ]]; then
    echo "error: cannot resolve config target: $path" >&2
    return 1
  fi
  target="$(readlink -f -- "$path")" || {
    echo "error: cannot resolve config target: $path" >&2
    return 1
  }
  [[ -f "$target" ]] || {
    echo "error: config target is not a regular file: $path" >&2
    return 1
  }
  printf '%s\n' "$target"
}

install_hypr_module() {
  local src="$SCRIPT_DIR/hypr/kakaotalk.lua"
  local dst_dir="$HOME_DIR/.config/hypr"
  local dst="$dst_dir/kakaotalk.lua"

  mkdir -p "$dst_dir"
  cp -a "$src" "$dst"
}

install_launcher() {
  local dst_dir="$HOME_DIR/.local/bin"
  mkdir -p "$dst_dir"

  if [[ -f "$SCRIPT_DIR/bin/omarchy-kakaotalk" ]]; then
    cp -a "$SCRIPT_DIR/bin/omarchy-kakaotalk" "$dst_dir/omarchy-kakaotalk"
    chmod +x "$dst_dir/omarchy-kakaotalk"
  fi

  if [[ -f "$SCRIPT_DIR/bin/omarchy-kakaotalk-clip-bridge" ]]; then
    cp -a "$SCRIPT_DIR/bin/omarchy-kakaotalk-clip-bridge" "$dst_dir/omarchy-kakaotalk-clip-bridge"
    chmod +x "$dst_dir/omarchy-kakaotalk-clip-bridge"
  fi

  if [[ -f "$SCRIPT_DIR/doctor.sh" ]]; then
    cp -a "$SCRIPT_DIR/doctor.sh" "$dst_dir/omarchy-kakaotalk-doctor"
    chmod +x "$dst_dir/omarchy-kakaotalk-doctor"
  fi
}

ensure_hyprland_require() {
  local config_path="$HOME_DIR/.config/hypr/hyprland.lua"
  local config tmp

  [[ -e "$config_path" || -L "$config_path" ]] || return 0
  config="$(resolve_regular_file_target "$config_path")"

  if awk '
      function is_require(line, module, normalized) {
        normalized = line
        sub(/[[:space:]]*--.*$/, "", normalized)
        gsub(/[[:space:]]/, "", normalized)
        return normalized == "require(\"" module "\")" ||
          normalized == "require(\047" module "\047)"
      }
      is_require($0, "hypr.kakaotalk") { found = 1 }
      END { exit(found ? 0 : 1) }
    ' "$config"; then
    return 0
  fi

  tmp="$(mktemp "${config}.tmp.XXXXXX")"
  if ! awk '
      function is_require(line, module, normalized) {
        normalized = line
        sub(/[[:space:]]*--.*$/, "", normalized)
        gsub(/[[:space:]]/, "", normalized)
        return normalized == "require(\"" module "\")" ||
          normalized == "require(\047" module "\047)"
      }
      BEGIN { inserted = 0 }
      !inserted && is_require($0, "hypr.windows") {
        print
        print "require(\"hypr.kakaotalk\")"
        inserted = 1
        next
      }
      !inserted && is_require($0, "hypr.autostart") {
        print
        print "require(\"hypr.kakaotalk\")"
        inserted = 1
        next
      }
      !inserted && is_require($0, "default.hypr.toggles") {
        print "require(\"hypr.kakaotalk\")"
        inserted = 1
      }
      { print }
      END { if (!inserted) print "require(\"hypr.kakaotalk\")" }
    ' "$config" >"$tmp" ||
    ! chmod --reference="$config" "$tmp" ||
    ! mv -f "$tmp" "$config"; then
    rm -f "$tmp"
    return 1
  fi
}

XIM_CHANGED=0

ensure_fcitx5_xim() {
  local src="$SCRIPT_DIR/fcitx5/conf/xim.conf"
  local dst_dir="$HOME_DIR/.config/fcitx5/conf"
  local dst_path="$dst_dir/xim.conf"
  local target tmp

  mkdir -p "$dst_dir"
  if [[ ! -e "$dst_path" && ! -L "$dst_path" ]]; then
    cp -a "$src" "$dst_path"
    XIM_CHANGED=1
    return 0
  fi

  target="$(resolve_regular_file_target "$dst_path")"
  tmp="$(mktemp "${target}.tmp.XXXXXX")"
  if ! awk '
      BEGIN { replaced = 0 }
      /^[[:space:]]*UseOnTheSpot[[:space:]]*=/ {
        if (!replaced) {
          print "UseOnTheSpot=True"
          replaced = 1
        }
        next
      }
      { print }
      END {
        if (!replaced) {
          print "UseOnTheSpot=True"
        }
      }
    ' "$target" >"$tmp"; then
    rm -f "$tmp"
    return 1
  fi

  if cmp -s "$target" "$tmp"; then
    rm -f "$tmp"
    return 0
  fi

  if ! chmod --reference="$target" "$tmp" || ! mv -f "$tmp" "$target"; then
    rm -f "$tmp"
    return 1
  fi
  XIM_CHANGED=1
}

install_hypr_module
install_launcher
ensure_hyprland_require
ensure_fcitx5_xim

if [[ "$SKIP_RELOAD" -eq 0 ]]; then
  if command -v hyprctl >/dev/null 2>&1; then
    hyprctl reload >/dev/null || echo "warning: hyprctl reload failed" >&2
  fi
  if [[ "$XIM_CHANGED" -eq 1 ]] && command -v systemctl >/dev/null 2>&1; then
    if systemctl --user is-active --quiet omarchy-fcitx5.service 2>/dev/null; then
      systemctl --user restart omarchy-fcitx5.service ||
        echo "warning: failed to restart omarchy-fcitx5.service" >&2
      echo "note: restarted omarchy-fcitx5.service; restart running Wine/KakaoTalk processes to reconnect XIM" >&2
    fi
  fi
fi

if [[ "$SETUP_BOTTLE" -eq 1 ]]; then
  bash "$SCRIPT_DIR/setup-bottle.sh" --home "$HOME_DIR" "${BOTTLE_ARGS[@]}"
fi
