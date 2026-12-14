#!/usr/bin/env bash
set -euo pipefail

HOME_DIR="$HOME"
BOTTLE_NAME="${OMARCHY_KAKAOTALK_BOTTLE:-KakaoTalk}"
BACKEND_MODE="${OMARCHY_KAKAOTALK_BACKEND:-auto}"
CHECK_UPDATE=0
NETWORK_CHECK=0

usage() {
  cat >&2 <<'EOF'
usage: doctor.sh [OPTIONS]

Diagnose KakaoTalk on Arch Linux / Omarchy: compositor integration (Hyprland / Niri / generic),
Fcitx5 XIM, Soda 11 prefix optimizations, Windows NLM (netprofm + nsiproxy), live memory/CPU,
and disk usage.

options:
  --backend MODE    Prefix backend: auto | standalone | bottles (default: auto)
  --bottle NAME     Prefix/Bottle name (default: KakaoTalk)
  --home DIR        Target home directory (default: $HOME)
  --check-update    Query Soda 11 catalog for newer runners
  --network-check   Also probe HTTPS reachability to Kakao CDN
  -h, --help        Show this help
EOF
  exit 2
}

require_value() {
  [[ $# -ge 2 && -n "$2" ]] || usage
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --backend)
      require_value "$@"
      BACKEND_MODE="$2"
      shift 2
      ;;
    --bottle)
      require_value "$@"
      BOTTLE_NAME="$2"
      shift 2
      ;;
    --home)
      require_value "$@"
      HOME_DIR="$2"
      shift 2
      ;;
    --check-update)
      CHECK_UPDATE=1
      shift
      ;;
    --network-check)
      NETWORK_CHECK=1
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

STANDALONE_ROOT="$HOME_DIR/.local/share/omarchy-kakaotalk"
STANDALONE_PREFIX="$STANDALONE_ROOT/prefixes/$BOTTLE_NAME"
BOTTLES_ROOT="$HOME_DIR/.local/share/bottles"
BOTTLES_PREFIX="$BOTTLES_ROOT/bottles/$BOTTLE_NAME"

if [[ "$BACKEND_MODE" == "standalone" ]] || [[ "$BACKEND_MODE" == "auto" && ( -f "$STANDALONE_PREFIX/prefix.env" || -d "$STANDALONE_PREFIX/drive_c" ) ]]; then
  BACKEND="standalone"
  DATA_ROOT="$STANDALONE_ROOT"
  BOTTLE_DIR="$STANDALONE_PREFIX"
elif [[ "$BACKEND_MODE" == "bottles" ]] || [[ "$BACKEND_MODE" == "auto" && -f "$BOTTLES_PREFIX/bottle.yml" ]]; then
  BACKEND="bottles"
  DATA_ROOT="$BOTTLES_ROOT"
  BOTTLE_DIR="$BOTTLES_PREFIX"
else
  BACKEND="standalone"
  DATA_ROOT="$STANDALONE_ROOT"
  BOTTLE_DIR="$STANDALONE_PREFIX"
fi
RUNNERS_DIR="$DATA_ROOT/runners"

PASS_COUNT=0
WARN_COUNT=0
FAIL_COUNT=0

ok()   { PASS_COUNT=$((PASS_COUNT + 1)); printf '[OK]   %s\n' "$*"; }
warn() { WARN_COUNT=$((WARN_COUNT + 1)); printf '[WARN] %s\n' "$*"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '[FAIL] %s\n' "$*"; }
info() { printf '[INFO] %s\n' "$*"; }

echo "=== 1. Compositor & Fcitx5 Integration ==="

if [[ -f "$HOME_DIR/.config/hypr/hyprland.lua" || -f "$HOME_DIR/.config/hypr/kakaotalk.lua" ]]; then
  if [[ -f "$HOME_DIR/.config/hypr/kakaotalk.lua" ]]; then
    ok "hypr/kakaotalk.lua installed ($HOME_DIR/.config/hypr/kakaotalk.lua)"
  else
    fail "hypr/kakaotalk.lua missing — run ./install.sh or omarchy-kakaotalk-install"
  fi
  if [[ -f "$HOME_DIR/.config/hypr/hyprland.lua" ]]; then
    if grep -qE 'require\(["'\'']hypr\.kakaotalk["'\'']\)' "$HOME_DIR/.config/hypr/hyprland.lua"; then
      ok "hyprland.lua loads require(\"hypr.kakaotalk\")"
    else
      fail "hyprland.lua does not require(\"hypr.kakaotalk\") — run ./install.sh"
    fi
  fi
  if command -v hyprctl >/dev/null 2>&1 && [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
    cfg_err="$(hyprctl configerrors 2>/dev/null || true)"
    if [[ -z "${cfg_err//[[:space:]]/}" ]]; then
      ok "hyprctl configerrors: clean"
    else
      fail "hyprctl configerrors reported errors: $cfg_err"
    fi
  else
    info "hyprctl check skipped (no active HYPRLAND_INSTANCE_SIGNATURE)"
  fi
elif [[ -f "$HOME_DIR/.config/niri/config.kdl" || -f "$HOME_DIR/.config/niri/kakaotalk.kdl" ]]; then
  if [[ -f "$HOME_DIR/.config/niri/kakaotalk.kdl" ]]; then
    ok "niri/kakaotalk.kdl installed ($HOME_DIR/.config/niri/kakaotalk.kdl)"
  else
    fail "niri/kakaotalk.kdl missing — run ./install.sh or omarchy-kakaotalk-install"
  fi
  if [[ -f "$HOME_DIR/.config/niri/config.kdl" ]]; then
    if grep -Eq '^[[:space:]]*include[[:space:]]+"(\./)?kakaotalk\.kdl"' "$HOME_DIR/.config/niri/config.kdl"; then
      ok "niri/config.kdl includes kakaotalk.kdl"
    else
      fail "niri/config.kdl does not include kakaotalk.kdl — run ./install.sh"
    fi
  fi
  if command -v niri >/dev/null 2>&1 && [[ -f "$HOME_DIR/.config/niri/config.kdl" ]]; then
    if niri validate -c "$HOME_DIR/.config/niri/config.kdl" >/dev/null 2>&1; then
      ok "niri validate: clean"
    else
      fail "niri validate failed for $HOME_DIR/.config/niri/config.kdl"
    fi
  fi
  if command -v xwayland-satellite >/dev/null 2>&1; then
    ok "xwayland-satellite installed (required for Wine XWayland on Niri)"
  else
    warn "xwayland-satellite not found — install xwayland-satellite for Wine under Niri"
  fi
elif [[ -f "$HOME_DIR/.config/hypr/hyprland.conf" || -f "$HOME_DIR/.config/hypr/kakaotalk.conf" ]]; then
  if [[ -f "$HOME_DIR/.config/hypr/kakaotalk.conf" ]]; then
    ok "hypr/kakaotalk.conf installed ($HOME_DIR/.config/hypr/kakaotalk.conf)"
  else
    fail "hypr/kakaotalk.conf missing — run ./install.sh"
  fi
  if [[ -f "$HOME_DIR/.config/hypr/hyprland.conf" ]]; then
    if grep -q 'kakaotalk\.conf' "$HOME_DIR/.config/hypr/hyprland.conf"; then
      ok "hyprland.conf sources kakaotalk.conf"
    else
      fail "hyprland.conf does not source kakaotalk.conf — run ./install.sh"
    fi
  fi
else
  info "Generic Wayland/X11 session (no Hyprland/Niri config detected)"
fi

if [[ -x "$HOME_DIR/.local/bin/omarchy-kakaotalk-clip-bridge" ]] || command -v omarchy-kakaotalk-clip-bridge >/dev/null 2>&1; then
  ok "Wayland PNG->BMP clipboard bridge installed (Ctrl+V image paste)"
else
  warn "omarchy-kakaotalk-clip-bridge missing — run ./install.sh for Ctrl+V PNG image paste"
fi

if [[ -f "$HOME_DIR/.config/fcitx5/conf/xim.conf" ]] && grep -qE '^[[:space:]]*UseOnTheSpot[[:space:]]*=[[:space:]]*True' "$HOME_DIR/.config/fcitx5/conf/xim.conf"; then
  ok "fcitx5 xim.conf has UseOnTheSpot=True"
else
  fail "fcitx5 xim.conf missing UseOnTheSpot=True — run ./install.sh"
fi

if command -v systemctl >/dev/null 2>&1 && systemctl --user is-active --quiet omarchy-fcitx5.service 2>/dev/null; then
  ok "omarchy-fcitx5.service is active"
elif pgrep -x fcitx5 >/dev/null 2>&1; then
  ok "fcitx5 process is running"
else
  warn "fcitx5 is not running in this session"
fi

echo
echo "=== 2. Prefix, Runner & Memory Optimization (backend=$BACKEND) ==="

RUNNER_NAME=""
if [[ "$BACKEND" == "bottles" ]]; then
  if [[ -f "$BOTTLE_DIR/bottle.yml" ]]; then
    ok "Bottle exists: $BOTTLE_DIR"
    eval "$(
      python3 - "$BOTTLE_DIR/bottle.yml" <<'PY'
import pathlib, shlex, sys, yaml
data = yaml.safe_load(pathlib.Path(sys.argv[1]).read_text()) or {}
params = data.get("Parameters") or {}
dlls = data.get("DLL_Overrides") or {}
inherited = data.get("Inherited_Environment_Variables") or []

print(f"RUNNER_NAME={shlex.quote(str(data.get('Runner') or ''))}")
print(f"BOTTLE_WAYLAND={shlex.quote(str(bool(params.get('wayland', False))))}")
print(f"BOTTLE_RENDERER={shlex.quote(str(params.get('renderer') or ''))}")
print(f"WAYLAND_INHERITED={shlex.quote('1' if 'WAYLAND_DISPLAY' in inherited else '0')}")
print(f"XMODIFIERS_INHERITED={shlex.quote('1' if 'XMODIFIERS' in inherited else '0')}")

missing_disabled = [
    m for m in ("winebth.sys", "winebus.sys", "winehid.sys", "wineusb.sys", "tabtip.exe")
    if dlls.get(m, None) != ""
]
print(f"MISSING_DISABLED={shlex.quote(','.join(missing_disabled))}")
PY
    )"

    if [[ -n "$RUNNER_NAME" && -x "$RUNNERS_DIR/$RUNNER_NAME/bin/wine" ]]; then
      ok "Runner installed: $RUNNER_NAME"
    else
      fail "Configured runner missing or not executable: ${RUNNER_NAME:-unset}"
    fi

    [[ "$BOTTLE_WAYLAND" == "False" ]] && ok "Bottle Wayland driver disabled (XWayland mode)" || fail "Bottle has wayland=True (breaks Fcitx5 XIM)"
    [[ "$BOTTLE_RENDERER" == "gl" || "$BOTTLE_RENDERER" == "gdi" ]] && ok "Bottle renderer: $BOTTLE_RENDERER" || warn "Bottle renderer is '${BOTTLE_RENDERER:-unset}' (recommended: gl or gdi)"
    [[ "$WAYLAND_INHERITED" == "0" ]] && ok "WAYLAND_DISPLAY not inherited by Bottle" || fail "WAYLAND_DISPLAY is still in Inherited_Environment_Variables"
    [[ "$XMODIFIERS_INHERITED" == "1" ]] && ok "XMODIFIERS inherited by Bottle" || fail "XMODIFIERS missing from Inherited_Environment_Variables"

    if [[ -z "$MISSING_DISABLED" ]]; then
      ok "Unused Wine daemons/drivers disabled (winebth, winebus, winehid, wineusb, tabtip)"
    else
      warn "Some optional memory/bloat overrides missing in bottle.yml: $MISSING_DISABLED — run ./setup-bottle.sh"
    fi
  else
    fail "Bottle '$BOTTLE_NAME' not found at $BOTTLE_DIR"
  fi
else
  if [[ -d "$BOTTLE_DIR/drive_c" ]]; then
    ok "Standalone prefix exists: $BOTTLE_DIR"
    if [[ -f "$BOTTLE_DIR/prefix.env" ]]; then
      RUNNER_NAME="$(awk -F'=' '$1 == "RUNNER" { gsub(/^["'\'']|["'\'']$/, "", $2); print $2; exit }' "$BOTTLE_DIR/prefix.env")"
      PREFIX_RENDERER="$(awk -F'=' '$1 == "RENDERER" { gsub(/^["'\'']|["'\'']$/, "", $2); print $2; exit }' "$BOTTLE_DIR/prefix.env")"
      [[ "$PREFIX_RENDERER" == "gl" || "$PREFIX_RENDERER" == "gdi" ]] && ok "Prefix renderer: $PREFIX_RENDERER" || warn "Prefix renderer is '${PREFIX_RENDERER:-unset}'"
    fi
    if [[ -n "$RUNNER_NAME" && -x "$RUNNERS_DIR/$RUNNER_NAME/bin/wine" ]]; then
      ok "Runner installed: $RUNNER_NAME"
    else
      fail "Configured runner missing or not executable: ${RUNNER_NAME:-unset}"
    fi
  else
    fail "Standalone prefix '$BOTTLE_NAME' not found at $BOTTLE_DIR — run omarchy-kakaotalk-setup --install-kakaotalk"
  fi
fi

if [[ -f "$BOTTLE_DIR/system.reg" ]]; then
  sysreg_bytes="$(stat -c '%s' "$BOTTLE_DIR/system.reg")"
  sysreg_mb="$((sysreg_bytes / 1024 / 1024))"
  if (( sysreg_mb <= 20 )); then
    ok "system.reg size healthy (${sysreg_mb} MiB)"
  else
    fail "system.reg bloated (${sysreg_mb} MiB > 20 MiB) — check winebth.sys override"
  fi
fi

if [[ -d "$BOTTLE_DIR/drive_c/windows/Fonts" ]]; then
  shopt -s nullglob
  arial_left=("$BOTTLE_DIR/drive_c/windows/Fonts"/Arial*.TTF "$BOTTLE_DIR/drive_c/windows/Fonts"/arial*.ttf)
  shopt -u nullglob
  if [[ ${#arial_left[@]} -eq 0 ]]; then
    ok "Arial*.TTF quarantined (prevents RichEdit Korean tofu boxes)"
  else
    warn "Arial*.TTF still present in Fonts/ (${#arial_left[@]} files) — run setup-bottle.sh"
  fi

  if [[ -s "$BOTTLE_DIR/drive_c/windows/Fonts/NotoEmoji-Regular.ttf" ]]; then
    ok "Vector NotoEmoji-Regular.ttf installed (renders Unicode emojis in Win32 GDI)"
  else
    warn "NotoEmoji-Regular.ttf missing (Unicode emojis may render as tofu boxes) — run setup-bottle.sh"
  fi
fi

if [[ -f "$BOTTLE_DIR/user.reg" ]]; then
  repl_font="$(awk -F'"' '/^"Arial"="/ { print $4; exit }' "$BOTTLE_DIR/user.reg" || true)"
  if [[ -n "$repl_font" ]]; then
    ok "Wine font replacement active: Arial -> $repl_font"
  else
    warn "No Arial font replacement found in user.reg — run setup-bottle.sh"
  fi
fi

echo
echo "=== 3. NLM (Network List Manager) & Networking ==="

if [[ -n "$RUNNER_NAME" && -d "$RUNNERS_DIR/$RUNNER_NAME" ]]; then
  missing_net_dlls=()
  for dll in netprofm.dll nsi.dll iphlpapi.dll secur32.dll schannel.dll; do
    if [[ ! -f "$RUNNERS_DIR/$RUNNER_NAME/lib/wine/i386-windows/$dll" && \
          ! -f "$RUNNERS_DIR/$RUNNER_NAME/lib/wine/x86_64-windows/$dll" ]]; then
      missing_net_dlls+=("$dll")
    fi
  done
  if [[ ${#missing_net_dlls[@]} -eq 0 ]]; then
    ok "Runner ships NLM & TLS DLLs (netprofm, nsi, iphlpapi, secur32, schannel)"
  else
    fail "Runner missing networking DLLs: ${missing_net_dlls[*]}"
  fi
fi

if [[ -f "$BOTTLE_DIR/system.reg" ]]; then
  if grep -qi 'dcb00c01-570f-4a9b-8d69-199fdba5723b' "$BOTTLE_DIR/system.reg" && \
     grep -qi 'netprofm\.dll' "$BOTTLE_DIR/system.reg"; then
    ok "NLM COM class CLSID_NetworkListManager -> netprofm.dll registered"
  else
    fail "CLSID_NetworkListManager (netprofm.dll) missing from system.reg"
  fi

  nlm_svc_status="$(
    python3 - "$BOTTLE_DIR/system.reg" <<'PY'
import pathlib, re, sys
txt = pathlib.Path(sys.argv[1]).read_text(errors="ignore")
disabled = []
for svc in ("nsiproxy", "NDIS"):
    m = re.search(rf'^\[System\\\\ControlSet001\\\\Services\\\\{svc}\][^\n]*\n(.*?)(?=^\[|\Z)', txt, re.M | re.S | re.I)
    if m and re.search(r'^"Start"=dword:0*4\b', m.group(1), re.M | re.I):
        disabled.append(svc)
print(",".join(disabled))
PY
  )"
  if [[ -z "$nlm_svc_status" ]]; then
    ok "Kernel network services (nsiproxy, NDIS) enabled for NLM reconnect"
  else
    fail "Critical network services disabled in system.reg: $nlm_svc_status"
  fi
fi

if [[ "$NETWORK_CHECK" -eq 1 ]]; then
  if command -v curl >/dev/null 2>&1 && curl -fsSI --max-time 5 "https://app-pc.kakaocdn.net/talk/win32/KakaoTalk_Setup.exe" >/dev/null 2>&1; then
    ok "HTTPS reachability to Kakao CDN verified"
  else
    warn "HTTPS reachability check to Kakao CDN failed"
  fi
fi

echo
echo "=== 4. Live Process, Memory (PSS/RSS) & NLM Runtime ==="

kakao_pid="$(pgrep -f 'KakaoTalk(\.exe|UI\.exe)' 2>/dev/null | head -n1 || true)"
if [[ -n "$kakao_pid" ]]; then
  ok "KakaoTalk running (PID $kakao_pid)"

  python3 - "$BOTTLE_DIR" <<'PY'
import glob, sys

tot_pss = tot_rss = 0
procs = []
unwanted = []
nsiproxy_loaded = False
winebus_loaded = False

for p in glob.glob("/proc/[0-9]*"):
    try:
        comm = open(f"{p}/comm").read().strip()
        cmd = open(f"{p}/cmdline").read().replace("\0", " ").strip()
    except OSError:
        continue
    if comm in ("bash", "python3", "sh"):
        continue
    if not any(k in cmd or k in comm for k in ("KakaoTalk", "wineserver", "windows\\system32")):
        continue
    pss = rss = 0
    try:
        for line in open(f"{p}/smaps_rollup"):
            if line.startswith("Pss:"): pss = int(line.split()[1])
            elif line.startswith("Rss:"): rss = int(line.split()[1])
    except OSError:
        continue
    tot_pss += pss
    tot_rss += rss
    procs.append((pss, rss, comm))
    if comm == "tabtip.exe":
        unwanted.append("tabtip.exe")
    if comm == "winedevice.exe":
        try:
            maps = open(f"{p}/maps").read()
            if "nsiproxy.sys" in maps:
                nsiproxy_loaded = True
            if "winebus.sys" in maps or "winebth.sys" in maps:
                winebus_loaded = True
        except OSError:
            pass

print(f"[INFO] Live Wine footprint ({len(procs)} procs): PSS={tot_pss/1024:.1f} MiB, RSS={tot_rss/1024:.1f} MiB")
if unwanted or winebus_loaded:
    bad = unwanted + (["winebus/winebth"] if winebus_loaded else [])
    print(f"[WARN] Unoptimized Wine components still loaded: {', '.join(bad)} (restart KakaoTalk after setup)")
else:
    print("[OK]   No tabtip.exe or winebus/winebth drivers loaded")

if nsiproxy_loaded:
    print("[OK]   Live winedevice.exe has nsiproxy.sys loaded (NLM runtime healthy)")
else:
    print("[WARN] nsiproxy.sys not seen in live winedevice.exe")
PY

  if command -v ss >/dev/null 2>&1; then
    sock_count="$(ss -tunp 2>/dev/null | grep -cE 'KakaoTalk|wineserver' || true)"
    if (( sock_count > 0 )); then
      ok "Active KakaoTalk TCP connections: $sock_count"
    else
      warn "No active KakaoTalk TCP connections observed right now"
    fi
  fi

  ws_cpu="$(ps -C wineserver -o %cpu= 2>/dev/null | awk '{sum+=$1} END {printf "%.1f", sum+0}')"
  if awk -v c="$ws_cpu" 'BEGIN { exit (c > 30.0) ? 1 : 0 }'; then
    ok "wineserver CPU usage healthy (${ws_cpu}%)"
  else
    warn "wineserver CPU usage elevated (${ws_cpu}%) — inspect system.reg bloat"
  fi
else
  info "KakaoTalk is not currently running (live memory/socket checks skipped)"
fi

echo
echo "=== 5. Disk Usage & Soda Runner Updates ==="

if [[ -d "$DATA_ROOT" ]]; then
  for sub in prefixes bottles runners temp templates backups; do
    if [[ -d "$DATA_ROOT/$sub" ]]; then
      sz="$(du -sh "$DATA_ROOT/$sub" 2>/dev/null | awk '{print $1}')"
      info "Disk $DATA_ROOT/$sub: $sz"
    fi
  done

  if [[ -d "$DATA_ROOT/temp" ]]; then
    temp_mb="$(( $(du -sk "$DATA_ROOT/temp" 2>/dev/null | awk '{print $1}') / 1024 ))"
    if (( temp_mb >= 100 )); then
      warn "Temp cache holds ${temp_mb} MiB — reclaim with omarchy-kakaotalk-setup --prune-cache"
    fi
  fi

  if [[ -d "$RUNNERS_DIR" ]]; then
    runner_cnt="$(find "$RUNNERS_DIR" -maxdepth 1 -mindepth 1 -type d -name 'soda-*' | wc -l)"
    if (( runner_cnt > 1 )); then
      warn "$runner_cnt Soda runners installed (~1 GiB each) — clean unused with omarchy-kakaotalk-setup --prune-runners"
    fi
  fi
fi

if [[ "$CHECK_UPDATE" -eq 1 ]]; then
  if [[ -x "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/setup-bottle.sh" ]]; then
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/setup-bottle.sh" --home "$HOME_DIR" --backend "$BACKEND" --bottle "$BOTTLE_NAME" --check-runner-update || warn "Could not query Soda catalog"
  elif command -v omarchy-kakaotalk-setup >/dev/null 2>&1; then
    omarchy-kakaotalk-setup --home "$HOME_DIR" --backend "$BACKEND" --bottle "$BOTTLE_NAME" --check-runner-update || warn "Could not query Soda catalog"
  fi
fi

echo
printf 'Summary: %d ok, %d warnings, %d failures\n' "$PASS_COUNT" "$WARN_COUNT" "$FAIL_COUNT"
(( FAIL_COUNT == 0 ))
