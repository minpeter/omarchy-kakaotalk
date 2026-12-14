#!/usr/bin/env bash
set -euo pipefail

HOME_DIR="$HOME"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ASSET_DIR="$SCRIPT_DIR"
if [[ ! -d "$ASSET_DIR/fcitx5" && -d "/usr/share/omarchy-kakaotalk/fcitx5" ]]; then
  ASSET_DIR="/usr/share/omarchy-kakaotalk"
fi
COMPOSITOR_MODE="auto"
SKIP_RELOAD=0
SETUP_BOTTLE=0
BOTTLE_ARGS=()

usage() {
  cat >&2 <<'EOF'
usage: install.sh [--home DIR] [--compositor auto|omarchy|hyprland|niri|none] [--skip-reload] [--setup-bottle [setup-bottle.sh args...]]

Installs Linux host integration for KakaoTalk (Arch Linux / Omarchy / Hyprland / Niri / generic DE):
  - Omarchy Hyprland: ~/.config/hypr/kakaotalk.lua + require("hypr.kakaotalk") in hyprland.lua
  - Vanilla Hyprland: ~/.config/hypr/kakaotalk.conf + source line in hyprland.conf
  - Niri:             ~/.config/niri/kakaotalk.kdl + include "kakaotalk.kdl" in config.kdl
  - Fcitx5 XIM:       ~/.config/fcitx5/conf/xim.conf (UseOnTheSpot=True)
  - CLI helpers:      ~/.local/bin/omarchy-kakaotalk{,-clip-bridge,-doctor,-setup} (when run from repo)

Pass --setup-bottle to also run setup-bottle.sh (all following flags are forwarded,
e.g. --backend standalone|bottles, --font-weight regular|medium|bold, --dpi 134, --install-kakaotalk).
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
    --compositor)
      require_value "$@"
      COMPOSITOR_MODE="$2"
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

case "$COMPOSITOR_MODE" in
  auto|omarchy|hyprland|niri|none) ;;
  *)
    echo "error: unsupported --compositor '$COMPOSITOR_MODE' (use: auto, omarchy, hyprland, niri, none)" >&2
    exit 2
    ;;
esac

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

detect_compositor() {
  if [[ "$COMPOSITOR_MODE" != "auto" ]]; then
    printf '%s\n' "$COMPOSITOR_MODE"
    return 0
  fi
  if [[ -e "$HOME_DIR/.config/hypr/hyprland.lua" || -L "$HOME_DIR/.config/hypr/hyprland.lua" ]]; then
    printf 'omarchy\n'
  elif [[ -e "$HOME_DIR/.config/niri/config.kdl" || -L "$HOME_DIR/.config/niri/config.kdl" ]]; then
    printf 'niri\n'
  elif [[ -e "$HOME_DIR/.config/hypr/hyprland.conf" || -L "$HOME_DIR/.config/hypr/hyprland.conf" ]]; then
    printf 'hyprland\n'
  elif [[ -d "/usr/share/omarchy" ]] || command -v hyprctl >/dev/null 2>&1; then
    printf 'omarchy\n'
  elif command -v niri >/dev/null 2>&1; then
    printf 'niri\n'
  else
    printf 'none\n'
  fi
}

COMPOSITOR="$(detect_compositor)"

install_hypr_lua_module() {
  local src="$ASSET_DIR/hypr/kakaotalk.lua"
  local dst_dir="$HOME_DIR/.config/hypr"
  local dst="$dst_dir/kakaotalk.lua"

  mkdir -p "$dst_dir"
  cp -a "$src" "$dst"
}

install_hypr_conf_module() {
  local src="$ASSET_DIR/hypr/kakaotalk.conf"
  local dst_dir="$HOME_DIR/.config/hypr"
  local dst="$dst_dir/kakaotalk.conf"
  local config_path="$dst_dir/hyprland.conf"
  local config tmp

  mkdir -p "$dst_dir"
  cp -a "$src" "$dst"

  [[ -e "$config_path" || -L "$config_path" ]] || return 0
  config="$(resolve_regular_file_target "$config_path")"

  if grep -Eq '^[[:space:]]*source[[:space:]]*=[[:space:]]*(~|\$HOME|[^#]*)/\.config/hypr/kakaotalk\.conf([[:space:]]*(#.*)?)?$' "$config"; then
    return 0
  fi

  tmp="$(mktemp "${config}.tmp.XXXXXX")"
  if ! { cat "$config"; printf '\nsource = ~/.config/hypr/kakaotalk.conf\n'; } >"$tmp" ||
    ! chmod --reference="$config" "$tmp" ||
    ! mv -f "$tmp" "$config"; then
    rm -f "$tmp"
    return 1
  fi
}

install_niri_module() {
  local src="$ASSET_DIR/niri/kakaotalk.kdl"
  local dst_dir="$HOME_DIR/.config/niri"
  local dst="$dst_dir/kakaotalk.kdl"
  local config_path="$dst_dir/config.kdl"
  local config tmp

  mkdir -p "$dst_dir"
  cp -a "$src" "$dst"

  [[ -e "$config_path" || -L "$config_path" ]] || return 0
  config="$(resolve_regular_file_target "$config_path")"

  if grep -Eq '^[[:space:]]*include[[:space:]]+"(\./)?kakaotalk\.kdl"' "$config"; then
    return 0
  fi

  tmp="$(mktemp "${config}.tmp.XXXXXX")"
  if ! { cat "$config"; printf '\ninclude "kakaotalk.kdl"\n'; } >"$tmp" ||
    ! chmod --reference="$config" "$tmp" ||
    ! mv -f "$tmp" "$config"; then
    rm -f "$tmp"
    return 1
  fi
}

install_launcher() {
  # When running from a Git checkout, install CLI helpers into ~/.local/bin.
  # When installed system-wide via PKGBUILD (/usr/bin/omarchy-kakaotalk-*),
  # $SCRIPT_DIR/bin does not exist and /usr/bin already provides the commands.
  [[ -d "$SCRIPT_DIR/bin" ]] || return 0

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

  if [[ -f "$SCRIPT_DIR/setup-bottle.sh" ]]; then
    cp -a "$SCRIPT_DIR/setup-bottle.sh" "$dst_dir/omarchy-kakaotalk-setup"
    chmod +x "$dst_dir/omarchy-kakaotalk-setup"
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
  local src="$ASSET_DIR/fcitx5/conf/xim.conf"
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

case "$COMPOSITOR" in
  omarchy)
    install_hypr_lua_module
    ensure_hyprland_require
    ;;
  hyprland)
    install_hypr_conf_module
    ;;
  niri)
    install_niri_module
    ;;
  none)
    ;;
esac

install_launcher
ensure_fcitx5_xim

if [[ "$SKIP_RELOAD" -eq 0 ]]; then
  if [[ "$COMPOSITOR" == "omarchy" || "$COMPOSITOR" == "hyprland" ]] && command -v hyprctl >/dev/null 2>&1; then
    hyprctl reload >/dev/null || echo "warning: hyprctl reload failed" >&2
  elif [[ "$COMPOSITOR" == "niri" ]] && command -v niri >/dev/null 2>&1 && [[ -n "${NIRI_SOCKET:-}" ]]; then
    niri msg action load-config-file >/dev/null 2>&1 || true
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
  if [[ -f "$SCRIPT_DIR/setup-bottle.sh" ]]; then
    bash "$SCRIPT_DIR/setup-bottle.sh" --home "$HOME_DIR" "${BOTTLE_ARGS[@]}"
  elif command -v omarchy-kakaotalk-setup >/dev/null 2>&1; then
    omarchy-kakaotalk-setup --home "$HOME_DIR" "${BOTTLE_ARGS[@]}"
  else
    echo "error: setup-bottle.sh / omarchy-kakaotalk-setup not found" >&2
    exit 1
  fi
fi
