#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOME_DIR="$HOME"
BOTTLE_NAME="KakaoTalk"
RUNNER_NAME=""
RUNNER_CHANNEL="auto"
CHECK_RUNNER_UPDATE=0
UPDATE_RUNNER=0
BACKUP_BEFORE_SWITCH=1
PRUNE_CACHE=0
PRUNE_RUNNERS=0
FONT_WEIGHT="medium"
FONT_FAMILY=""
CUSTOM_DPI=""
RENDERER_MODE="auto"
INSTALL_KAKAOTALK=0
INSTALLER_PATH=""
INSTALL_DESKTOP=1
DRY_RUN=0

KAKAOTALK_DOWNLOAD_URL="https://app-pc.kakaocdn.net/talk/win32/KakaoTalk_Setup.exe"
NOTO_EMOJI_VECTOR_URL="https://raw.githubusercontent.com/google/fonts/main/ofl/notoemoji/NotoEmoji%5Bwght%5D.ttf"
WINE_OVERRIDES="winebth.sys=;winebus.sys=;winehid.sys=;wineusb.sys=;tabtip.exe=;winemenubuilder="

usage() {
  cat >&2 <<'EOF'
usage: setup-bottle.sh [OPTIONS]

Idempotently create, optimize, or update the KakaoTalk Bottles prefix for Omarchy:
  - Installs or updates a Soda 11 runner (with automatic CoW backup on runner switches)
  - Disables winebth/winebus/winehid/wineusb drivers & tabtip.exe (cuts RAM & prevents
    900MB+ system.reg bloat while keeping nsiproxy/ndis/netprofm NLM intact)
  - Configures XWayland + OpenGL + Fcitx5 XIM environment
  - Installs Noto Sans CJK KR (+ Noto Color Emoji) and fixes RichEdit Korean tofu boxes
  - Allows choosing UI/input font weight (regular / medium / bold) or custom font family
  - Optionally installs KakaoTalk silently (/S), registers desktop launcher, and prunes cache

options:
  --bottle NAME                 Bottle name (default: KakaoTalk)
  --runner NAME                 Explicit Bottles runner name (e.g. soda-11.0-39-experimental)
  --runner-channel CHANNEL      Soda 11 channel: auto | stable | experimental (default: auto)
  --check-runner-update         Check Bottles catalog for newer Soda 11 runners and exit
  --update-runner               Upgrade Bottle to latest Soda 11 runner for --runner-channel
  --no-backup                   Skip automatic CoW prefix backup when switching runners
  --prune-cache                 Remove leftover archives in ~/.local/share/bottles/temp/
  --prune-runners               Remove unused soda-* runners not referenced by any Bottle
  --prune                       Shorthand for --prune-cache --prune-runners
  --font-weight WEIGHT          Korean font weight: regular | medium | bold (default: medium)
  --font-family FAMILY          Explicit Wine font family name (overrides --font-weight)
  --renderer MODE               WineD3D renderer: auto | gl | gdi (default: auto; uses gdi on llvmpipe)
  --dpi N                       Set Bottle & Wine DPI (e.g. 96 or 134)
  --install-kakaotalk           Download and silently install official KakaoTalk_Setup.exe
  --installer PATH              Install KakaoTalk silently from a local installer .exe
  --no-desktop                  Skip installing ~/.local/share/applications/kakaotalk.desktop
  --home DIR                    Target home directory (default: $HOME)
  --dry-run                     Print resolved configuration without making changes
  -h, --help                    Show this help
EOF
  exit 2
}

require_value() {
  [[ $# -ge 2 && -n "$2" ]] || usage
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --bottle)
      require_value "$@"
      BOTTLE_NAME="$2"
      shift 2
      ;;
    --runner)
      require_value "$@"
      RUNNER_NAME="$2"
      shift 2
      ;;
    --runner-channel)
      require_value "$@"
      RUNNER_CHANNEL="$2"
      shift 2
      ;;
    --check-runner-update)
      CHECK_RUNNER_UPDATE=1
      shift
      ;;
    --update-runner)
      UPDATE_RUNNER=1
      shift
      ;;
    --no-backup)
      BACKUP_BEFORE_SWITCH=0
      shift
      ;;
    --prune-cache)
      PRUNE_CACHE=1
      shift
      ;;
    --prune-runners)
      PRUNE_RUNNERS=1
      shift
      ;;
    --prune)
      PRUNE_CACHE=1
      PRUNE_RUNNERS=1
      shift
      ;;
    --font-weight)
      require_value "$@"
      FONT_WEIGHT="$2"
      shift 2
      ;;
    --font-family)
      require_value "$@"
      FONT_FAMILY="$2"
      shift 2
      ;;
    --renderer)
      require_value "$@"
      RENDERER_MODE="$2"
      shift 2
      ;;
    --dpi)
      require_value "$@"
      CUSTOM_DPI="$2"
      shift 2
      ;;
    --install-kakaotalk)
      INSTALL_KAKAOTALK=1
      shift
      ;;
    --installer)
      require_value "$@"
      INSTALLER_PATH="$2"
      INSTALL_KAKAOTALK=1
      shift 2
      ;;
    --no-desktop)
      INSTALL_DESKTOP=0
      shift
      ;;
    --home)
      require_value "$@"
      HOME_DIR="$2"
      shift 2
      ;;
    --dry-run)
      DRY_RUN=1
      shift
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
  echo "error: --home must be an existing absolute directory" >&2
  exit 2
}

case "$RUNNER_CHANNEL" in
  auto|stable|experimental) ;;
  *)
    echo "error: unsupported --runner-channel '$RUNNER_CHANNEL' (use: auto, stable, experimental)" >&2
    exit 2
    ;;
esac

case "$RENDERER_MODE" in
  auto|gl|gdi) ;;
  *)
    echo "error: unsupported --renderer '$RENDERER_MODE' (use: auto, gl, gdi)" >&2
    exit 2
    ;;
esac

resolve_renderer() {
  if [[ "$RENDERER_MODE" != "auto" ]]; then
    printf '%s\n' "$RENDERER_MODE"
    return 0
  fi
  if command -v glxinfo >/dev/null 2>&1 && [[ -n "${DISPLAY:-}" ]]; then
    if glxinfo -B 2>/dev/null | grep -qiE 'Accelerated:\s*no|llvmpipe|softpipe'; then
      printf '%s\n' "gdi"
      return 0
    fi
  fi
  printf '%s\n' "gl"
}

RESOLVED_RENDERER="$(resolve_renderer)"

if [[ -n "$CUSTOM_DPI" && ! "$CUSTOM_DPI" =~ ^[0-9]+$ ]]; then
  echo "error: --dpi must be a positive integer (e.g. 96 or 134)" >&2
  exit 2
fi

resolve_font_family() {
  if [[ -n "$FONT_FAMILY" ]]; then
    printf '%s\n' "$FONT_FAMILY"
    return 0
  fi
  case "$FONT_WEIGHT" in
    regular)
      printf '%s\n' "Noto Sans CJK KR DemiLight"
      ;;
    medium)
      printf '%s\n' "Noto Sans CJK KR Medium"
      ;;
    bold)
      printf '%s\n' "Noto Sans CJK KR Black"
      ;;
    *)
      echo "error: unsupported --font-weight '$FONT_WEIGHT' (use: regular, medium, bold)" >&2
      exit 2
      ;;
  esac
}

RESOLVED_FONT="$(resolve_font_family)"
BOTTLES_ROOT="$HOME_DIR/.local/share/bottles"
BOTTLE_DIR="$BOTTLES_ROOT/bottles/$BOTTLE_NAME"

read_bottle_runner() {
  [[ -f "$BOTTLE_DIR/bottle.yml" ]] || return 0
  awk -F': *' '$1 == "Runner" { gsub(/^["'\'']|["'\'']$/, "", $2); print $2; exit }' "$BOTTLE_DIR/bottle.yml"
}

CURRENT_RUNNER="$(read_bottle_runner)"

if [[ "$DRY_RUN" -eq 1 ]]; then
  cat <<EOF
dry-run:
  home: $HOME_DIR
  bottle: $BOTTLE_NAME ($BOTTLE_DIR)
  current_runner: ${CURRENT_RUNNER:-none}
  runner: ${RUNNER_NAME:-auto(soda-11.*)}
  runner_channel: $RUNNER_CHANNEL
  check_runner_update: $CHECK_RUNNER_UPDATE
  update_runner: $UPDATE_RUNNER
  backup_before_switch: $BACKUP_BEFORE_SWITCH
  prune_cache: $PRUNE_CACHE
  prune_runners: $PRUNE_RUNNERS
  font_weight: $FONT_WEIGHT
  font_family: $RESOLVED_FONT
  renderer: $RESOLVED_RENDERER ($RENDERER_MODE)
  dpi: ${CUSTOM_DPI:-unchanged}
  install_kakaotalk: $INSTALL_KAKAOTALK
  installer: ${INSTALLER_PATH:-$KAKAOTALK_DOWNLOAD_URL}
  install_desktop: $INSTALL_DESKTOP
EOF
  exit 0
fi

for cmd in bottles-cli python3; do
  command -v "$cmd" >/dev/null 2>&1 || {
    echo "error: required command not found: $cmd" >&2
    exit 1
  }
done

query_soda_catalog() {
  # Prints: <latest_stable>\t<latest_experimental>\t<selected>
  local channel="$1"
  local current="$2"
  HOME="$HOME_DIR" PYTHONPATH=/usr/share/bottles python3 - "$channel" "$current" <<'PY'
import sys
from bottles.backend.managers.manager import Manager

channel, current = sys.argv[1], sys.argv[2]
m = Manager(g_settings=None, check_connection=True, is_cli=True)
catalog = m.component_manager.fetch_catalog().get("wine", {})

def ver_key(name: str):
    return [(0, int(p)) if p.isdigit() else (1, p) for p in name.replace("-", ".").split(".")]

sodas = {k: v for k, v in catalog.items() if k.startswith("soda-11.")}
if not sodas:
    raise SystemExit("error: no soda-11.* runner found in Bottles catalog")

stable = sorted([k for k, v in sodas.items() if v.get("Channel") == "stable"], key=ver_key)
all_sorted = sorted(sodas.keys(), key=ver_key)

latest_stable = stable[-1] if stable else ""
latest_exp = all_sorted[-1] if all_sorted else ""

effective_channel = channel
if effective_channel == "auto":
    if current and "experimental" in current:
        effective_channel = "experimental"
    elif latest_stable:
        effective_channel = "stable"
    else:
        effective_channel = "experimental"

if effective_channel == "stable" and latest_stable:
    selected = latest_stable
else:
    selected = latest_exp

print(f"{latest_stable}\t{latest_exp}\t{selected}")
PY
}

if [[ "$CHECK_RUNNER_UPDATE" -eq 1 ]]; then
  catalog_line="$(query_soda_catalog "$RUNNER_CHANNEL" "$CURRENT_RUNNER" | tail -n1)"
  IFS=$'\t' read -r latest_stable latest_exp selected <<<"$catalog_line"
  echo "Soda 11 runner status (bottle=$BOTTLE_NAME):"
  echo "  current:      ${CURRENT_RUNNER:-none}"
  echo "  stable:       ${latest_stable:-none}"
  echo "  experimental: ${latest_exp:-none}"
  echo "  selected ($RUNNER_CHANNEL): $selected"
  if [[ -n "$CURRENT_RUNNER" && "$CURRENT_RUNNER" == "$selected" ]]; then
    echo "  status:       up-to-date"
  elif [[ -z "$CURRENT_RUNNER" ]]; then
    echo "  status:       bottle not created yet"
  else
    echo "  status:       update available -> run ./setup-bottle.sh --update-runner --runner-channel $RUNNER_CHANNEL"
  fi
  exit 0
fi

install_runner_from_catalog() {
  local target="$1"
  if [[ -x "$BOTTLES_ROOT/runners/$target/bin/wine" ]]; then
    echo "Runner '$target' is already installed."
    return 0
  fi

  echo "Installing Soda runner '$target' via Bottles catalog..."
  HOME="$HOME_DIR" PYTHONPATH=/usr/share/bottles python3 - "$target" <<'PY'
import sys
from bottles.backend.managers.manager import Manager

target = sys.argv[1]
m = Manager(g_settings=None, check_connection=True, is_cli=True)
res = m.component_manager.install(component_type="runner", component_name=target)
if not getattr(res, "status", False):
    raise SystemExit(f"error: failed to install runner {target}: {getattr(res, 'message', '')}")
PY

  [[ -x "$BOTTLES_ROOT/runners/$target/bin/wine" ]] || {
    echo "error: installed runner wine binary not found for '$target'" >&2
    exit 1
  }
}

ensure_soda_runner() {
  if [[ -n "$RUNNER_NAME" ]]; then
    install_runner_from_catalog "$RUNNER_NAME"
    return 0
  fi

  if [[ "$UPDATE_RUNNER" -eq 1 ]]; then
    local catalog_line latest_stable latest_exp selected
    catalog_line="$(query_soda_catalog "$RUNNER_CHANNEL" "$CURRENT_RUNNER" | tail -n1)"
    IFS=$'\t' read -r latest_stable latest_exp selected <<<"$catalog_line"
    RUNNER_NAME="$selected"
    echo "Resolved Soda 11 runner ($RUNNER_CHANNEL): $RUNNER_NAME (current: ${CURRENT_RUNNER:-none})"
    install_runner_from_catalog "$RUNNER_NAME"
    return 0
  fi

  if [[ -n "$CURRENT_RUNNER" && -x "$BOTTLES_ROOT/runners/$CURRENT_RUNNER/bin/wine" ]]; then
    RUNNER_NAME="$CURRENT_RUNNER"
    echo "Keeping Bottle's configured runner: $RUNNER_NAME"
    return 0
  fi

  if [[ -d "$BOTTLES_ROOT/runners" ]]; then
    local existing
    existing="$(find "$BOTTLES_ROOT/runners" -maxdepth 1 -mindepth 1 -type d -name 'soda-11.*' -printf '%f\n' | sort -V | tail -n1 || true)"
    if [[ -n "$existing" && -x "$BOTTLES_ROOT/runners/$existing/bin/wine" ]]; then
      RUNNER_NAME="$existing"
      echo "Using installed Soda runner: $RUNNER_NAME"
      return 0
    fi
  fi

  local catalog_line latest_stable latest_exp selected
  catalog_line="$(query_soda_catalog "$RUNNER_CHANNEL" "$CURRENT_RUNNER" | tail -n1)"
  IFS=$'\t' read -r latest_stable latest_exp selected <<<"$catalog_line"
  RUNNER_NAME="$selected"
  install_runner_from_catalog "$RUNNER_NAME"
}

stop_bottle() {
  local r
  for r in "$CURRENT_RUNNER" "$RUNNER_NAME"; do
    if [[ -n "$r" && -x "$BOTTLES_ROOT/runners/$r/bin/wineserver" && -d "$BOTTLE_DIR" ]]; then
      env WINEPREFIX="$BOTTLE_DIR" "$BOTTLES_ROOT/runners/$r/bin/wineserver" -k 2>/dev/null || true
      env WINEPREFIX="$BOTTLE_DIR" "$BOTTLES_ROOT/runners/$r/bin/wineserver" -w 2>/dev/null || true
    fi
  done
  if [[ -f "$BOTTLE_DIR/bottle.yml" ]]; then
    HOME="$HOME_DIR" bottles-cli stop -b "$BOTTLE_NAME" 2>/dev/null || true
  fi
}

backup_bottle_if_switching_runner() {
  [[ "$BACKUP_BEFORE_SWITCH" -eq 1 ]] || return 0
  [[ -f "$BOTTLE_DIR/bottle.yml" ]] || return 0
  [[ -n "$CURRENT_RUNNER" && "$CURRENT_RUNNER" != "$RUNNER_NAME" ]] || return 0

  local backup_root="$BOTTLES_ROOT/backups"
  local ts backup_path
  ts="$(date +%Y%m%d-%H%M%S)"
  backup_path="$backup_root/${BOTTLE_NAME}-pre-${CURRENT_RUNNER}-${ts}"
  mkdir -p "$backup_root"
  chmod 700 "$backup_root"
  echo "Switching runner ($CURRENT_RUNNER -> $RUNNER_NAME); creating CoW backup at $backup_path..."
  cp -a --reflink=auto "$BOTTLE_DIR" "$backup_path"
  chmod 700 "$backup_path"
}

ensure_bottle() {
  if [[ -f "$BOTTLE_DIR/bottle.yml" ]]; then
    echo "Updating existing Bottle: $BOTTLE_NAME"
    return 0
  fi

  echo "Creating Bottle '$BOTTLE_NAME' with runner '$RUNNER_NAME'..."
  HOME="$HOME_DIR" bottles-cli new \
    --bottle-name "$BOTTLE_NAME" \
    --environment application \
    --arch win64 \
    --runner "$RUNNER_NAME"
}

configure_bottle_yml() {
  python3 - "$BOTTLE_DIR/bottle.yml" "$RUNNER_NAME" "$CUSTOM_DPI" "$RESOLVED_RENDERER" <<'PY'
import pathlib, sys, yaml

path = pathlib.Path(sys.argv[1])
runner = sys.argv[2]
custom_dpi = sys.argv[3]
renderer = sys.argv[4]

data = yaml.safe_load(path.read_text())
data["Runner"] = runner
data["Windows"] = "win10"

params = dict(data.get("Parameters") or {})
params["dxvk"] = False
params["vkd3d"] = False
params["d7vk"] = False
params["wayland"] = False
params["renderer"] = renderer
params["sync"] = "fsync"
if custom_dpi:
    params["custom_dpi"] = int(custom_dpi)
data["Parameters"] = params

dlls = dict(data.get("DLL_Overrides") or {})
for mod in ("winebth.sys", "winebus.sys", "winehid.sys", "wineusb.sys", "tabtip.exe"):
    dlls[mod] = ""
data["DLL_Overrides"] = dlls

env_vars = dict(data.get("Environment_Variables") or {})
env_vars.update({
    "QSG_RENDER_LOOP": "threaded",
    "QSG_RHI_BACKEND": "opengl",
    "QT_OPENGL": "desktop",
    "QT_QUICK_BACKEND": "rhi",
    "WAYLAND_DISPLAY": "",
    "WINEDEBUG": "-all",
})
data["Environment_Variables"] = env_vars

inherited = [v for v in (data.get("Inherited_Environment_Variables") or []) if v != "WAYLAND_DISPLAY"]
if "XMODIFIERS" not in inherited:
    inherited.append("XMODIFIERS")
data["Inherited_Environment_Variables"] = inherited

path.write_text(yaml.safe_dump(data, sort_keys=True, allow_unicode=True))
PY
}

install_fonts_and_quarantine_arial() {
  local fonts_dir="$BOTTLE_DIR/drive_c/windows/Fonts"
  local disabled_dir="$BOTTLE_DIR/drive_c/windows/Fonts.disabled"
  mkdir -p "$fonts_dir" "$disabled_dir"

  # Copy ONLY the selected weight's NotoSansCJK TTC + Bold (for headings) + Emoji.
  # Keeping Fonts/ slim (~50 MB instead of 130 MB of redundant 19 MB TTC collections)
  # cuts Wine font-mmap RAM (~20 MiB PSS) and speeds up chatroom/dialog open latency.
  local selected_ttc="NotoSansCJK-Medium.ttc"
  if [[ -z "$FONT_FAMILY" ]]; then
    case "$FONT_WEIGHT" in
      regular) selected_ttc="NotoSansCJK-DemiLight.ttc" ;;
      medium)  selected_ttc="NotoSansCJK-Medium.ttc" ;;
      bold)    selected_ttc="NotoSansCJK-Black.ttc" ;;
    esac
  fi

  local f base
  for f in \
    "/usr/share/fonts/noto-cjk/$selected_ttc" \
    /usr/share/fonts/noto-cjk/NotoSansCJK-Bold.ttc \
    /usr/share/fonts/noto/NotoSansSymbols2-Regular.ttf \
    /usr/share/fonts/noto/NotoColorEmoji.ttf; do
    if [[ -f "$f" ]]; then
      cp -u "$f" "$fonts_dir/"
    fi
  done

  # Wine's Win32 GDI cannot render bitmap-only CBDT/CBLC emoji fonts (NotoColorEmoji.ttf),
  # causing Unicode emojis (😀🔥🎉🚀👍) to show as ☒ tofu boxes in chat bubbles.
  # Fetch Google's official vector outline NotoEmoji-Regular.ttf (1.9 MB, OFL) once.
  if [[ ! -s "$fonts_dir/NotoEmoji-Regular.ttf" ]] && command -v curl >/dev/null 2>&1; then
    local tmp_emoji
    tmp_emoji="$(mktemp --suffix=.ttf)"
    if curl -fsSL --max-time 15 -o "$tmp_emoji" "$NOTO_EMOJI_VECTOR_URL" 2>/dev/null && [[ -s "$tmp_emoji" ]]; then
      mv -f "$tmp_emoji" "$fonts_dir/NotoEmoji-Regular.ttf"
    else
      rm -f "$tmp_emoji"
    fi
  fi

  # Move unused redundant NotoSansCJK weight TTCs aside so FreeType/Wine does not
  # scan/mmap 80+ MB of duplicate CJK collections on every window creation.
  for base in \
    NotoSansCJK-Regular.ttc \
    NotoSansCJK-DemiLight.ttc \
    NotoSansCJK-Medium.ttc \
    NotoSansCJK-Black.ttc; do
    if [[ "$base" != "$selected_ttc" && -f "$fonts_dir/$base" ]]; then
      mv -f "$fonts_dir/$base" "$disabled_dir/"
    fi
  done

  # Quarantine Arial*.TTF installed by Bottles' arial32 dependency: Wine's builtin
  # RichEdit20W selects installed Arial.TTF directly and ignores FontLink for Hangul,
  # causing Korean tofu boxes (□□□) in KakaoTalk's chat input box. Moving Arial*.TTF
  # aside lets HKCU\Software\Wine\Fonts\Replacements substitute our Korean font cleanly.
  shopt -s nullglob
  for f in "$fonts_dir"/Arial*.TTF "$fonts_dir"/arial*.ttf; do
    mv -f "$f" "$disabled_dir/"
  done
  shopt -u nullglob
}

configure_wine_registry() {
  local runner_bin="$BOTTLES_ROOT/runners/$RUNNER_NAME/bin"
  local wine_bin="$runner_bin/wine"
  local wineserver_bin="$runner_bin/wineserver"

  # Block KakaoTalk auto-startup (-bystartup) and Mono/Gecko prompts during offline
  # prefix maintenance so wineboot/regedit finish fast and wineserver -w never blocks.
  local maint_overrides="${WINE_OVERRIDES};KakaoTalk.exe=;KakaoTalkUI.exe=;mscoree=d;mshtml=d"
  local env_args=(
    WINEPREFIX="$BOTTLE_DIR"
    WINEDLLOVERRIDES="$maint_overrides"
    WINEDEBUG="-all"
    DISPLAY="${DISPLAY:-:0}"
  )

  # If switching to a different Soda runner, update prefix metadata cleanly first.
  if [[ -n "$CURRENT_RUNNER" && "$CURRENT_RUNNER" != "$RUNNER_NAME" ]]; then
    echo "Updating Wine prefix metadata for runner '$RUNNER_NAME' (wineboot -u)..."
    env -u WAYLAND_DISPLAY "${env_args[@]}" "$wine_bin" wineboot -u >/dev/null 2>&1 || true
  fi

  # Apply all service disables, font replacements, and optional DPI in one regedit pass
  # (UTF-16LE with BOM so custom Korean --font-family names import cleanly too).
  local tmp_reg
  tmp_reg="$(mktemp --suffix=.reg)"
  python3 - "$tmp_reg" "$RESOLVED_FONT" "$CUSTOM_DPI" "$RESOLVED_RENDERER" <<'PY'
import pathlib, sys

out_path, font_name, custom_dpi, renderer = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
esc = font_name.replace("\\", "\\\\").replace('"', '\\"')

lines = ["Windows Registry Editor Version 5.00", ""]

# 1. Disable unused Bluetooth/USB/HID kernel drivers alongside DLL overrides.
#    Keep nsiproxy & NDIS enabled so Windows NLM (netprofm.dll) and network
#    reconnect continue working after Wi-Fi switches or suspend/resume.
for svc in ("winebth", "winebus", "winehid", "wineusb"):
    lines.append(f"[HKEY_LOCAL_MACHINE\\System\\CurrentControlSet\\Services\\{svc}]")
    lines.append('"Start"=dword:00000004')
    lines.append("")

# 2. Configure Korean font replacements with the selected weight/family.
lines.append("[HKEY_CURRENT_USER\\Software\\Wine\\Fonts\\Replacements]")
for name in (
    "Arial",
    "Malgun Gothic",
    "Gulim",
    "Dotum",
    "Batang",
    "Gungsuh",
    "Segoe UI",
    "Tahoma",
    "MS Shell Dlg",
    "MS Shell Dlg 2",
):
    lines.append(f'"{name}"="{esc}"')
lines.append("")

# 2b. Link Korean fonts & Segoe UI Emoji -> vector Noto Emoji + Noto Sans Symbols 2
#     so Unicode emojis (😀🔥🎉🚀👍) and symbols render cleanly in Win32 GDI bubbles.
def reg_multi_sz(items):
    raw = ("\0".join(items) + "\0\0").encode("utf-16-le")
    return "hex(7):" + ",".join(f"{b:02x}" for b in raw)

link_val = reg_multi_sz([
    "NotoEmoji-Regular.ttf,Noto Emoji",
    "NotoSansSymbols2-Regular.ttf,Noto Sans Symbols 2",
])
lines.append("[HKEY_LOCAL_MACHINE\\Software\\Microsoft\\Windows NT\\CurrentVersion\\FontLink\\SystemLink]")
link_targets = {
    font_name,
    "Noto Sans CJK KR DemiLight",
    "Noto Sans CJK KR Medium",
    "Noto Sans CJK KR Black",
    "Segoe UI Emoji",
}
for target_font in sorted(link_targets):
    t_esc = target_font.replace("\\", "\\\\").replace('"', '\\"')
    lines.append(f'"{t_esc}"={link_val}')
lines.append("")

# 3. Reduce Windows UI animation & submenu hover lag (default MenuShowDelay=400ms).
lines.append("[HKEY_CURRENT_USER\\Control Panel\\Desktop]")
lines.append('"MenuShowDelay"="0"')
lines.append('"UserPreferencesMask"=hex:10,00,00,80,10,00,00,00')
if custom_dpi:
    dpi_hex = f"{int(custom_dpi):08x}"
    lines.append(f'"LogPixels"=dword:{dpi_hex}')
lines.append("")

lines.append("[HKEY_CURRENT_USER\\Control Panel\\Desktop\\WindowMetrics]")
lines.append('"MinAnimate"="0"')
lines.append("")

# 4. Sync WineD3D renderer (gl on hardware GPU; gdi avoids llvmpipe software GL lag).
lines.append("[HKEY_CURRENT_USER\\Software\\Wine\\Direct3D]")
lines.append(f'"renderer"="{renderer}"')
lines.append("")

# 5. Optional Wine Fonts DPI override.
if custom_dpi:
    dpi_hex = f"{int(custom_dpi):08x}"
    lines.append("[HKEY_CURRENT_USER\\Software\\Wine\\Fonts]")
    lines.append(f'"LogPixels"=dword:{dpi_hex}')
    lines.append("")

pathlib.Path(out_path).write_bytes(("\r\n".join(lines) + "\r\n").encode("utf-16"))
PY

  env -u WAYLAND_DISPLAY "${env_args[@]}" "$wine_bin" regedit /S "$tmp_reg" >/dev/null 2>&1
  rm -f "$tmp_reg"

  # Ensure any lingering background Wine daemons exit cleanly and flush registries.
  env WINEPREFIX="$BOTTLE_DIR" "$wineserver_bin" -k 2>/dev/null || true
  env WINEPREFIX="$BOTTLE_DIR" "$wineserver_bin" -w
}

install_kakaotalk_app() {
  [[ "$INSTALL_KAKAOTALK" -eq 1 ]] || return 0

  local exe_existing
  exe_existing="$(find "$BOTTLE_DIR/drive_c" -maxdepth 6 \( -iname 'KakaoTalkUI.exe' -o -iname 'KakaoTalk.exe' \) -type f 2>/dev/null | head -n1 || true)"
  if [[ -n "$exe_existing" && -z "$INSTALLER_PATH" ]]; then
    echo "KakaoTalk is already installed at: $exe_existing"
    return 0
  fi

  local installer="$INSTALLER_PATH"
  if [[ -z "$installer" ]]; then
    mkdir -p "$HOME_DIR/Downloads"
    installer="$HOME_DIR/Downloads/KakaoTalk_Setup.exe"
    echo "Downloading official KakaoTalk installer..."
    curl -fL -o "$installer" "$KAKAOTALK_DOWNLOAD_URL"
  fi
  [[ -f "$installer" ]] || {
    echo "error: installer not found: $installer" >&2
    exit 1
  }

  local runner_bin="$BOTTLES_ROOT/runners/$RUNNER_NAME/bin"
  echo "Running KakaoTalk silent installer (/S)..."
  env -u WAYLAND_DISPLAY \
    WINEPREFIX="$BOTTLE_DIR" \
    WINEDLLOVERRIDES="$WINE_OVERRIDES" \
    WINEDEBUG="-all" \
    DISPLAY="${DISPLAY:-:0}" \
    "$runner_bin/wine" "$installer" /S
  env WINEPREFIX="$BOTTLE_DIR" "$runner_bin/wineserver" -w
}

install_launcher_and_desktop() {
  local bin_dir="$HOME_DIR/.local/bin"
  local launcher="$bin_dir/omarchy-kakaotalk"
  mkdir -p "$bin_dir"
  cp -a "$SCRIPT_DIR/bin/omarchy-kakaotalk" "$launcher"
  chmod +x "$launcher"

  if [[ -f "$SCRIPT_DIR/bin/omarchy-kakaotalk-clip-bridge" ]]; then
    cp -a "$SCRIPT_DIR/bin/omarchy-kakaotalk-clip-bridge" "$bin_dir/omarchy-kakaotalk-clip-bridge"
    chmod +x "$bin_dir/omarchy-kakaotalk-clip-bridge"
  fi

  if [[ -f "$SCRIPT_DIR/doctor.sh" ]]; then
    cp -a "$SCRIPT_DIR/doctor.sh" "$bin_dir/omarchy-kakaotalk-doctor"
    chmod +x "$bin_dir/omarchy-kakaotalk-doctor"
  fi

  [[ "$INSTALL_DESKTOP" -eq 1 ]] || return 0

  local icon_dir="$HOME_DIR/.local/share/icons/hicolor/256x256/apps"
  local icon_path="$icon_dir/kakaotalk.png"
  local exe_path
  exe_path="$(find "$BOTTLE_DIR/drive_c" -maxdepth 6 \( -iname 'KakaoTalkUI.exe' -o -iname 'KakaoTalk.exe' \) -type f 2>/dev/null | head -n1 || true)"

  if [[ -n "$exe_path" ]] && command -v icoextract >/dev/null 2>&1 && command -v magick >/dev/null 2>&1; then
    local tmp_ico
    tmp_ico="$(mktemp --suffix=.ico)"
    if icoextract "$exe_path" "$tmp_ico" 2>/dev/null; then
      mkdir -p "$icon_dir"
      magick "${tmp_ico}[0]" -resize 256x256 "$icon_path" 2>/dev/null || true
    fi
    rm -f "$tmp_ico"
  fi

  local app_dir="$HOME_DIR/.local/share/applications"
  mkdir -p "$app_dir"
  cat >"$app_dir/kakaotalk.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=KakaoTalk
Comment=KakaoTalk on Omarchy (Bottles + Soda + Fcitx5)
Exec=$launcher
Icon=$(if [[ -f "$icon_path" ]]; then printf '%s' "$icon_path"; else printf 'kakaotalk'; fi)
Categories=Network;InstantMessaging;Chat;
StartupWMClass=steam_proton
Terminal=false
EOF
}

prune_bottles_artifacts() {
  if [[ "$PRUNE_CACHE" -eq 1 && -d "$BOTTLES_ROOT/temp" ]]; then
    local before_kb
    before_kb="$(du -sk "$BOTTLES_ROOT/temp" 2>/dev/null | awk '{print $1}')"
    find "$BOTTLES_ROOT/temp" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
    echo "Pruned Bottles temp cache (~$((before_kb / 1024)) MiB reclaimed)."
  fi

  if [[ "$PRUNE_RUNNERS" -eq 1 && -d "$BOTTLES_ROOT/runners" ]]; then
    python3 - "$BOTTLES_ROOT" "$RUNNER_NAME" <<'PY'
import pathlib, shutil, sys, yaml

root = pathlib.Path(sys.argv[1])
keep = {sys.argv[2]} if sys.argv[2] else set()

bottles_dir = root / "bottles"
if bottles_dir.is_dir():
    for yml in bottles_dir.glob("*/bottle.yml"):
        try:
            data = yaml.safe_load(yml.read_text()) or {}
            if data.get("Runner"):
                keep.add(str(data["Runner"]))
        except Exception:
            pass

removed = []
runners_dir = root / "runners"
for entry in sorted(runners_dir.iterdir()):
    if not entry.is_dir() or not entry.name.startswith("soda-"):
        continue
    if entry.name in keep:
        continue
    shutil.rmtree(entry)
    removed.append(entry.name)

if removed:
    print("Pruned unused Soda runners:", ", ".join(removed))
else:
    print("No unused Soda runners to prune.")
PY
  fi
}

link_linux_user_folders() {
  # Bottles isolates drive_c/users/<user>/{Desktop,Downloads,Pictures,...} as empty
  # directories by default, so Wine's Open file dialog cannot see Linux user files.
  # Safely symlink empty Bottle folders to real Linux $HOME_DIR folders (never
  # touching non-empty directories such as Documents/KakaoTalk Downloads).
  local wine_user_dir="$BOTTLE_DIR/drive_c/users/$(basename "$HOME_DIR")"
  [[ -d "$wine_user_dir" ]] || return 0

  local dir target
  for dir in Desktop Downloads Pictures Music Videos; do
    target="$HOME_DIR/$dir"
    [[ -d "$target" ]] || continue

    local bottle_path="$wine_user_dir/$dir"
    if [[ ! -L "$bottle_path" && -d "$bottle_path" ]]; then
      # Bottles creates an empty Pictures/Screenshots placeholder; remove only if empty.
      [[ "$dir" == "Pictures" && -d "$bottle_path/Screenshots" ]] && rmdir "$bottle_path/Screenshots" 2>/dev/null || true
      if [[ -z "$(ls -A "$bottle_path" 2>/dev/null)" ]]; then
        rmdir "$bottle_path" && ln -s "$target" "$bottle_path"
      fi
    elif [[ ! -e "$bottle_path" && ! -L "$bottle_path" ]]; then
      ln -s "$target" "$bottle_path"
    fi

    # Wine's Open dialog opens inside Documents by default; also link empty
    # Documents/{Downloads,Pictures,Music,Videos} placeholders there.
    local doc_path="$wine_user_dir/Documents/$dir"
    if [[ "$dir" != "Desktop" && -d "$wine_user_dir/Documents" ]]; then
      if [[ ! -L "$doc_path" && -d "$doc_path" ]]; then
        if [[ -z "$(ls -A "$doc_path" 2>/dev/null)" ]]; then
          rmdir "$doc_path" && ln -s "$target" "$doc_path"
        fi
      fi
    fi
  done

  # Expose KakaoTalk's received files directly in Linux ~/Downloads/KakaoTalk
  # so downloads are immediately visible in Omarchy Folio without digging into
  # ~/.local/share/bottles/.../Documents/KakaoTalk Downloads.
  local kt_dl="$wine_user_dir/Documents/KakaoTalk Downloads"
  if [[ -d "$HOME_DIR/Downloads" ]]; then
    mkdir -p "$kt_dl"
    if [[ ! -e "$HOME_DIR/Downloads/KakaoTalk" && ! -L "$HOME_DIR/Downloads/KakaoTalk" ]]; then
      ln -s "$kt_dl" "$HOME_DIR/Downloads/KakaoTalk"
    fi
  fi
}

ensure_soda_runner
ensure_bottle
stop_bottle
backup_bottle_if_switching_runner
configure_bottle_yml
install_fonts_and_quarantine_arial
link_linux_user_folders
configure_wine_registry
install_kakaotalk_app
install_launcher_and_desktop
prune_bottles_artifacts

echo "Done! Bottle '$BOTTLE_NAME' is ready (runner=$RUNNER_NAME, font='$RESOLVED_FONT')."
echo "Launch or restore from tray with: $HOME_DIR/.local/bin/omarchy-kakaotalk"
echo "Run diagnostics with:             $HOME_DIR/.local/bin/omarchy-kakaotalk --doctor"
