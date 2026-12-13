#!/bin/sh
# nexus-simplex-cli.sh — NeXuS Simple-X-CLI: the SimpleX chat core, headless, inside the SimpleX Flatpak runtime
# NeXuS: Sane • Simple • Secure • Stealthy • Beautiful
# Designed by HackenStacks · coded by Claude with HackenStacks · hackenstacks@protonmail.com
# Copyright (C) 2026 HackenStacks · SPDX-License-Identifier: AGPL-3.0-only (see LICENSE and NOTICE)
#
# Why the Flatpak runtime: the official SimpleX CLI is a glibc build and Alpine is musl. The SimpleX desktop
# Flatpak ships glibc, so the CLI runs unchanged inside its sandbox — no container, no build from source.
# One core, two windows: this core holds the database; the SimpleX desktop links to it ("Link a mobile").
#
# Help: nexus-simplex-cli.help.md (next to this script) · full story + how-to: README.md

set -u

# ── Settings — every one can be overridden from the environment ──────────────────────────────────────────
: "${NEXUS_HOME:=$HOME/NeXuS}"
: "${SIMPLEX_CONF:=${XDG_CONFIG_HOME:-$HOME/.config}/nexus/simplex-cli.conf}"   # written by init (no secrets)
[ -f "$SIMPLEX_CONF" ] && . "$SIMPLEX_CONF"
: "${SIMPLEX_FLATPAK_ID:=chat.simplex.simplex}"
: "${SIMPLEX_CLI_BIN:=${XDG_BIN_HOME:-$HOME/.local/bin}/simplex-chat}"
: "${SIMPLEX_DATA_DIR:=$HOME/.var/app/$SIMPLEX_FLATPAK_ID/data/nexus-core}"
: "${SIMPLEX_DB_PREFIX:=$SIMPLEX_DATA_DIR/nexus}"
: "${SIMPLEX_KEY_SOURCE:=keepassxc}"                       # keepassxc | file | secret-service
: "${SIMPLEX_KDBX:=$NEXUS_HOME/vault/nexus.kdbx}"
: "${SIMPLEX_KDBX_KEYFILE=$NEXUS_HOME/secrets/nexus.kdbx.keyx}"      # empty = no key file
: "${SIMPLEX_KDBX_ENTRY:=nexus-simplex-cli core key}"       # title, or full path like /Group/title
: "${SIMPLEX_KEY_FILE:=${XDG_CONFIG_HOME:-$HOME/.config}/nexus/secrets/simplex-core.key}"
: "${SIMPLEX_SOCKS=127.0.0.1:9050}"                         # Tor SOCKS; empty = direct (clearnet)
: "${SIMPLEX_ALLOW_NO_TOR:=0}"                              # 1 = start even when the SOCKS port is closed
: "${SIMPLEX_TMUX_SOCKET:=nexus-simplex}"
: "${SIMPLEX_SESSION:=core}"
_HERE=$(dirname "$(readlink -f "$0")")                      # this project's folder (files live together)
: "${SIMPLEX_TMUX_CONF:=$_HERE/nexus-simplex-tmux.conf}"     # the private tmux server's only config
: "${SIMPLEX_FEEDER:=$_HERE/nexus-simplex-keyfeed.py}"       # the sealed pipe: key → CLI, nothing between
: "${SIMPLEX_SEND_WAIT:=3}"
: "${SIMPLEX_SCREENSHOT_DIR:=$NEXUS_HOME/vault/screenshots}"
: "${SIMPLEX_ARCHIVE_DIR:=$NEXUS_HOME/archive/simplex-chat}"
: "${SIMPLEX_LOG_DIR:=$NEXUS_HOME/logs/apps}"                 # desktop output (simplex-desktop.log)
: "${SIMPLEX_GH_REPO:=simplex-chat/simplex-chat}"
: "${SIMPLEX_ASSET:=simplex-chat-ubuntu-24_04-x86_64}"

PROG=${0##*/}
S=$SIMPLEX_SESSION

# ── Output ────────────────────────────────────────────────────────────────────────────────────────────────
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
    C_OK=$(printf '\033[32m'); C_WARN=$(printf '\033[33m'); C_ERR=$(printf '\033[31m')
    C_DIM=$(printf '\033[2m'); C_B=$(printf '\033[1m'); C_OFF=$(printf '\033[0m')
else C_OK=; C_WARN=; C_ERR=; C_DIM=; C_B=; C_OFF=; fi
ok()   { printf '%s✓%s %s\n' "$C_OK" "$C_OFF" "$*"; }
info() { printf '%s·%s %s\n' "$C_DIM" "$C_OFF" "$*"; }
warn() { printf '%s!%s %s\n' "$C_WARN" "$C_OFF" "$*" >&2; }
die()  { printf '%s✗%s %s\n' "$C_ERR" "$C_OFF" "$*" >&2; exit 1; }

# ── Helpers ───────────────────────────────────────────────────────────────────────────────────────────────
TM() { tmux -L "$SIMPLEX_TMUX_SOCKET" -f "$SIMPLEX_TMUX_CONF" "$@"; }   # -f: only our config, never plugins
q()  { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }      # single-quote for sh
running() { TM has-session -t "$1" 2>/dev/null; }
alive()   { running "$1" && [ "$(TM display-message -p -t "$1" '#{pane_dead}' 2>/dev/null)" != 1 ]; }
pane()    { TM capture-pane -p -J -t "$1" -S -2000 2>/dev/null; }
db_exists() { [ -f "${SIMPLEX_DB_PREFIX}_chat.db" ]; }

# Commands into the core (never the key — the key only ever goes through the sealed pipe, see the feeder).
# Not in any process's argv (printf is a shell builtin); no send-keys (the trailing newline becomes Enter).
paste_to() {   # $1 = session, $2 = text
    printf '%s\n' "$2" | TM load-buffer -b nexus-sx - && TM paste-buffer -b nexus-sx -d -t "$1"
}

# wait until a NEW line matching $2 appears in session $1 (lines already there don't count); $3 = seconds
wait_new() {
    _base=$(pane "$1" | grep -cE "$2")
    _i=0
    while [ "$_i" -lt "$3" ]; do
        alive "$1" || return 2
        [ "$(pane "$1" | grep -cE "$2")" -gt "$_base" ] && return 0
        sleep 1; _i=$((_i + 1))
    done
    return 1
}
# wait until a line matching $2 exists at all (for fresh sessions)
wait_any() {
    _i=0
    while [ "$_i" -lt "$3" ]; do
        pane "$1" | grep -qE "$2" && return 0
        alive "$1" || return 2
        sleep 1; _i=$((_i + 1))
    done
    return 1
}
show_tail() { pane "$1" | grep -v '^[[:space:]]*$' | grep -v 'xrcp:/' | tail -n "${2:-8}"; }

# the command tmux runs: the CLI inside the Flatpak sandbox; $1 = extra CLI flags (fixed strings only)
core_cmd() {
    _fs="--filesystem=$(q "${SIMPLEX_CLI_BIN%/*}"):ro"
    case "$SIMPLEX_DATA_DIR" in
        "$HOME/.var/app/$SIMPLEX_FLATPAK_ID"/*) ;;                    # the app's own folder: always writable
        *) _fs="$_fs --filesystem=$(q "$SIMPLEX_DATA_DIR")" ;;
    esac
    _inner='exec "$SX_BIN" -d "$SX_DB" ${SX_SOCKS:+--socks-proxy "$SX_SOCKS"} $SX_EXTRA'
    printf 'flatpak run %s --env=SX_BIN=%s --env=SX_DB=%s --env=SX_SOCKS=%s --env=SX_EXTRA=%s --command=sh %s -c %s' \
        "$_fs" "$(q "$SIMPLEX_CLI_BIN")" "$(q "$SIMPLEX_DB_PREFIX")" "$(q "$SIMPLEX_SOCKS")" "$(q "${1:-}")" \
        "$(q "$SIMPLEX_FLATPAK_ID")" "$(q "$_inner")"
}
run_in_sandbox() {   # one-off: run the CLI with args, e.g. --version
    flatpak run --filesystem="${SIMPLEX_CLI_BIN%/*}":ro --command="$SIMPLEX_CLI_BIN" "$SIMPLEX_FLATPAK_ID" "$@"
}
cli_version() { run_in_sandbox --version 2>/dev/null | head -1 | sed 's/^SimpleX Chat //'; }

check_basics() {
    command -v flatpak >/dev/null || die "flatpak not installed"
    command -v tmux >/dev/null    || die "tmux not installed"
    flatpak info "$SIMPLEX_FLATPAK_ID" >/dev/null 2>&1 || die "Flatpak $SIMPLEX_FLATPAK_ID not installed (flatpak install flathub $SIMPLEX_FLATPAK_ID)"
    [ -x "$SIMPLEX_CLI_BIN" ] || die "CLI not found: $SIMPLEX_CLI_BIN — run: $PROG update"
}

tor_ok() {
    [ -n "$SIMPLEX_SOCKS" ] || return 0
    _h=${SIMPLEX_SOCKS%:*}; _p=${SIMPLEX_SOCKS##*:}; [ -n "$_h" ] || _h=127.0.0.1
    command -v nc >/dev/null || { warn "nc missing — can't check the SOCKS port"; return 0; }
    nc -z -w2 "$_h" "$_p" >/dev/null 2>&1
}
check_tor() {
    if [ -z "$SIMPLEX_SOCKS" ]; then
        warn "SIMPLEX_SOCKS is empty — the core will talk to SimpleX servers DIRECTLY (clearnet)"
    elif ! tor_ok; then
        [ "$SIMPLEX_ALLOW_NO_TOR" = 1 ] && { warn "Tor SOCKS $SIMPLEX_SOCKS is closed — starting anyway (no server traffic possible)"; return 0; }
        die "Tor SOCKS $SIMPLEX_SOCKS is closed. Start Tor: doas rc-service tor start   (or SIMPLEX_ALLOW_NO_TOR=1 for local-only work)"
    fi
}

# ── Database key (never printed, never on a command line) ─────────────────────────────────────────────────
kp() {   # keepassxc-cli <cmd> [opts] <db> ... with the key file when present; prompt goes to the terminal
    _cmd=$1; shift
    if [ -n "$SIMPLEX_KDBX_KEYFILE" ] && [ -f "$SIMPLEX_KDBX_KEYFILE" ]; then
        keepassxc-cli "$_cmd" --key-file "$SIMPLEX_KDBX_KEYFILE" "$@"
    else
        keepassxc-cli "$_cmd" "$@"
    fi
}
# The wrapper never touches the key. It only builds the command that prints it; the feeder
# (nexus-simplex-keyfeed.py) runs that command into a pipe only it holds and types the key straight into
# the CLI's own private terminal. No tmux buffer, no screen, no argv, no environment, no disk.
key_cmd() {   # prints a shell command (no secret in it) that prints the key on stdout
    case "$SIMPLEX_KEY_SOURCE" in
        keepassxc)
            command -v keepassxc-cli >/dev/null || die "keepassxc-cli not found"
            [ -f "$SIMPLEX_KDBX" ] || die "KeePassXC vault not found: $SIMPLEX_KDBX"
            _kf=; [ -n "$SIMPLEX_KDBX_KEYFILE" ] && [ -f "$SIMPLEX_KDBX_KEYFILE" ] && _kf="--key-file $(q "$SIMPLEX_KDBX_KEYFILE") "
            printf 'printf "KeePassXC — " >&2; exec keepassxc-cli show -s -a Password %s%s %s' \
                "$_kf" "$(q "$SIMPLEX_KDBX")" "$(q "$SIMPLEX_KDBX_ENTRY")" ;;
        file)
            [ -f "$SIMPLEX_KEY_FILE" ] || die "key file not found: $SIMPLEX_KEY_FILE"
            case "$(stat -c %a "$SIMPLEX_KEY_FILE")" in 600|400) ;; *) die "key file must be mode 600: $SIMPLEX_KEY_FILE" ;; esac
            printf 'exec head -n1 %s' "$(q "$SIMPLEX_KEY_FILE")" ;;
        secret-service)   # KeePassXC Secret Service: one exposed group, confirm on access, encrypted on the bus
            command -v secret-tool >/dev/null || die "secret-tool not found (apk add libsecret)"
            [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ] || die "no session bus — Secret Service needs the dbus-run-session login fix"
            printf 'exec secret-tool lookup Title %s' "$(q "${SIMPLEX_KDBX_ENTRY##*/}")" ;;
        *) die "SIMPLEX_KEY_SOURCE must be keepassxc, file or secret-service" ;;
    esac
}
need_feeder() {
    command -v python3 >/dev/null || die "python3 not found (it runs the sealed key pipe)"
    [ -f "$SIMPLEX_FEEDER" ] || die "key feeder missing: $SIMPLEX_FEEDER"
}
# init only: find the entry's full path once and remember it (one master-password prompt)
resolve_entry() {
    case "$SIMPLEX_KDBX_ENTRY" in /*) return 0 ;; esac
    printf '%sKeePassXC%s (finding the entry) — ' "$C_B" "$C_OFF" >&2
    _paths=$(kp search "$SIMPLEX_KDBX" "$SIMPLEX_KDBX_ENTRY" | awk -v t="/$SIMPLEX_KDBX_ENTRY" \
        'length($0) >= length(t) && substr($0, length($0) - length(t) + 1) == t')
    _n=$(printf '%s\n' "$_paths" | grep -c .)
    [ "$_n" -eq 0 ] && die "no entry titled \"$SIMPLEX_KDBX_ENTRY\" found — or the vault did not open (wrong master password / key file). Missing entry: create it in the KeePassXC GUI"
    [ "$_n" -gt 1 ] && die "$_n entries titled \"$SIMPLEX_KDBX_ENTRY\":
$_paths
Keep one, or set SIMPLEX_KDBX_ENTRY to the full path in $SIMPLEX_CONF"
    SIMPLEX_KDBX_ENTRY=$_paths
    ok "entry found: $SIMPLEX_KDBX_ENTRY"
}
save_conf() {
    mkdir -p "${SIMPLEX_CONF%/*}"
    {   echo "# nexus-simplex-cli.sh settings — written by '$PROG init' on $(date +%F). No secrets in here."
        echo ": \"\${SIMPLEX_KDBX_ENTRY:=$SIMPLEX_KDBX_ENTRY}\""
    } > "$SIMPLEX_CONF"
    ok "settings saved: $SIMPLEX_CONF"
}

# ── Commands ──────────────────────────────────────────────────────────────────────────────────────────────
cmd_init() {   # $1 = display name
    _name=${1:-}; [ -n "$_name" ] || die "usage: $PROG init \"<display name contacts will see>\""
    check_basics
    need_feeder
    db_exists && die "a database already exists at ${SIMPLEX_DB_PREFIX}_chat.db — init is only for the first time"
    alive "$S" && die "the core is running — stop it first"
    [ "$SIMPLEX_KEY_SOURCE" = keepassxc ] && resolve_entry
    _kc=$(key_cmd) || exit 1
    mkdir -p "$SIMPLEX_DATA_DIR" && chmod 700 "$SIMPLEX_DATA_DIR"

    info "1/2 creating the profile \"$_name\" (no key involved)…"
    SX_CORE_CMD=$(core_cmd) python3 -I "$SIMPLEX_FEEDER" create "$_name" || die "profile not created"

    info "2/2 encrypting the database — the key goes KeePassXC → CLI through a sealed pipe, never shown…"
    SX_CORE_CMD=$(core_cmd -m) SX_KEY_CMD=$_kc python3 -I "$SIMPLEX_FEEDER" encrypt \
        || die "encryption did not confirm — the database may be unencrypted; check: $PROG status"
    [ "$(head -c 15 "${SIMPLEX_DB_PREFIX}_chat.db")" = "SQLite format 3" ] && die "the database is still NOT encrypted"
    [ "$SIMPLEX_KEY_SOURCE" = keepassxc ] && save_conf
    ok "core created and encrypted: ${SIMPLEX_DB_PREFIX}_chat.db"
    info "next: $PROG start"
}

cmd_start() {
    check_basics
    need_feeder
    if running "$S"; then
        alive "$S" && { ok "core already running — $PROG attach"; return 0; }
        TM kill-session -t "$S"                                    # leftover of a failed unlock
    fi
    db_exists || die "no database yet — create the core first: $PROG init \"<display name>\""
    check_tor
    _kc=$(key_cmd) || exit 1
    _typed=0; [ "$SIMPLEX_KEY_SOURCE" = keepassxc ] && _typed=1
    if [ "$_typed" = 1 ] && ! { [ -t 0 ] && [ -t 1 ]; }; then
        die "start needs a terminal: you type the KeePassXC master password into the core's own window"
    fi
    # the pane's program is the feeder: it fetches the key itself and types it into the CLI's private terminal
    TM new-session -d -s "$S" -n core -x 160 -y 45 -e "SX_CORE_CMD=$(core_cmd)" -e "SX_KEY_CMD=$_kc" -e "SX_SESSION=$S" \
        "exec python3 -I $(q "$SIMPLEX_FEEDER") run" || die "could not open the core's tmux session"
    if [ "$_typed" = 1 ]; then
        info "the core's own window opens — type your KeePassXC master password there (it closes itself when the core is up)"
        TM attach -t "$S"
    fi
    if wait_any "$S" 'Current user:' 40; then
        ok "core running — $(pane "$S" | grep -m1 'Current user:')"
        info "use it: $PROG attach (detach: Ctrl-a, then d) · link the desktop: $PROG pair"
    else
        running "$S" && { show_tail "$S"; TM kill-session -t "$S" 2>/dev/null; }
        die "the core did not open — wrong master password or key, or the snoop check refused (see above)"
    fi
}

cmd_stop() {
    running "$S" || { info "core not running"; return 0; }
    alive "$S" || { TM kill-session -t "$S"; ok "cleared the window of a core that had already stopped"; return 0; }
    paste_to "$S" "/q"
    _i=0; while alive "$S" && [ "$_i" -lt 15 ]; do sleep 1; _i=$((_i + 1)); done
    alive "$S" && warn "core did not quit in 15 s — closing its session"
    running "$S" && TM kill-session -t "$S"
    ok "core stopped"
}

cmd_status() {
    printf '%sNeXuS Simple-X-CLI%s\n' "$C_B" "$C_OFF"
    if [ -x "$SIMPLEX_CLI_BIN" ]; then info "CLI        $SIMPLEX_CLI_BIN ($(cli_version))"; else warn "CLI        missing: $SIMPLEX_CLI_BIN"; fi
    _dv=$(flatpak info "$SIMPLEX_FLATPAK_ID" 2>/dev/null | sed -n 's/^ *Version: //p')
    info "desktop    Flatpak $SIMPLEX_FLATPAK_ID ${_dv:-not installed}"
    if db_exists; then
        if head -c 16 "${SIMPLEX_DB_PREFIX}_chat.db" | grep -q 'SQLite format 3'; then
            warn "database   ${SIMPLEX_DB_PREFIX}_chat.db — NOT encrypted"
        else info "database   ${SIMPLEX_DB_PREFIX}_chat.db (encrypted)"; fi
    else info "database   none yet ($PROG init)"; fi
    info "key        $SIMPLEX_KEY_SOURCE: $( [ "$SIMPLEX_KEY_SOURCE" = keepassxc ] && echo "$SIMPLEX_KDBX → $SIMPLEX_KDBX_ENTRY" || echo "$SIMPLEX_KEY_FILE")"
    if [ -z "$SIMPLEX_SOCKS" ]; then warn "network    DIRECT (no Tor)"
    elif tor_ok; then info "network    Tor SOCKS $SIMPLEX_SOCKS (open)"
    else warn "network    Tor SOCKS $SIMPLEX_SOCKS CLOSED"; fi
    if alive "$S"; then
        ok "core       running — $(pane "$S" | grep 'Current user:' | tail -1)"
        _n=$(pane "$S" | grep -cE 'session started with')
        [ "$_n" -gt 0 ] && info "links      $(pane "$S" | grep -E 'session started with|remote controller stopped' | tail -1)"
    else info "core       stopped"; fi
}

cmd_attach() { running "$S" || die "core not running — $PROG start"; TM attach -t "$S"; }
cmd_tail()   { running "$S" || die "core not running"; show_tail "$S" "${1:-20}"; }

cmd_send() {
    [ $# -gt 0 ] || die "usage: $PROG send \"/command\""
    alive "$S" || die "core not running — $PROG start"
    _before=$(pane "$S" | sed '/^[[:space:]]*$/d' | wc -l)
    paste_to "$S" "$*"
    sleep "$SIMPLEX_SEND_WAIT"
    pane "$S" | sed '/^[[:space:]]*$/d' | tail -n +"$((_before + 1))" | grep -v 'xrcp:/' | tail -n 40
}

cmd_pair() {   # [screenshot.png]
    alive "$S" || die "core not running — $PROG start"
    _png=${1:-}
    if [ -z "$_png" ]; then
        _png=$(ls -t "$SIMPLEX_SCREENSHOT_DIR"/*.png 2>/dev/null | head -1)
        [ -n "$_png" ] || die "no screenshot in $SIMPLEX_SCREENSHOT_DIR — or pass one: $PROG pair FILE.png"
    fi
    [ -f "$_png" ] || die "not a file: $_png"
    info "reading the QR code in ${_png##*/}…"
    _addr=$(python3 -I - "$_png" <<'PY'
import sys
try:
    import cv2
except ImportError:
    sys.exit("python OpenCV (cv2) missing — doas apk add py3-opencv")
img = cv2.imread(sys.argv[1])
if img is None:
    sys.exit("cannot read image")
det = cv2.QRCodeDetector()
for im in (img, cv2.resize(img, None, fx=2, fy=2, interpolation=cv2.INTER_NEAREST)):
    data, _, _ = det.detectAndDecode(im)
    if data:
        print(data)
        sys.exit(0)
sys.exit("no QR code found in the image")
PY
) || die "QR decode failed"
    case "$_addr" in xrcp:/*) ;; *) die "that QR code is not a SimpleX desktop link (xrcp:/…)" ;; esac
    paste_to "$S" "/connect remote ctrl $_addr"; _addr=
    if wait_new "$S" '^/verify remote ctrl [0-9 ]+$|remote controller stopped|error' 25; then
        _code=$(pane "$S" | grep -E '^/verify remote ctrl [0-9 ]+$' | tail -1 | sed 's|^/verify remote ctrl ||')
        if pane "$S" | tail -n 3 | grep -q 'remote controller stopped'; then
            die "the desktop link expired — open 'Link a mobile' again, screenshot right away, run $PROG pair"
        fi
        [ -n "$_code" ] || { show_tail "$S"; die "no session code"; }
        printf '\n%sSession code (compare with the desktop):%s\n  %s\n\n' "$C_B" "$C_OFF" "$_code"
        info "same code → $PROG verify      different → $PROG send '/stop remote ctrl'"
    else
        show_tail "$S"; die "no answer from the desktop in 25 s — link expired? open 'Link a mobile' again"
    fi
}

cmd_verify() {
    alive "$S" || die "core not running"
    _line=$(pane "$S" | grep -E '^/verify remote ctrl [0-9 ]+$' | tail -1)
    [ -n "$_line" ] || die "no pending session code — run $PROG pair first"
    paste_to "$S" "$_line"
    if wait_new "$S" 'session started with|error|stopped' 20 && pane "$S" | tail -n 3 | grep -q 'session started with'; then
        ok "$(pane "$S" | grep 'session started with' | tail -1)"
        info "the desktop now shows this core's profile"
    else show_tail "$S"; die "verify did not complete"; fi
}

cmd_links()  { cmd_send '/list remote ctrls'; }
cmd_unlink() {
    [ -n "${1:-}" ] || die "usage: $PROG unlink <id>   (ids: $PROG links)"
    cmd_send '/stop remote ctrl' >/dev/null; cmd_send "/delete remote ctrl $1"
}

# ── Graphical session — found from outside it too (Bifrost is an OpenRC service: no display, no bus) ──────
borrow_env() {   # $1 = variable name (fixed literal); copy it from the first session process that has it
    eval "_v=\${$1:-}"; [ -n "$_v" ] && return 0
    for _p in $(pgrep -u "$(id -u)" -x 'mako|fnott|dunst|swaync|waybar|foot|qterminal'); do
        _v=$(tr '\0' '\n' < "/proc/$_p/environ" 2>/dev/null | sed -n "s/^$1=//p")
        [ -n "$_v" ] && { eval "$1=\$_v"; export "${1?}"; return 0; }
    done
    return 1
}
session_env() {
    : "${XDG_RUNTIME_DIR:=/run/user/$(id -u)}"; export XDG_RUNTIME_DIR
    borrow_env WAYLAND_DISPLAY || for _s in "$XDG_RUNTIME_DIR"/wayland-*; do
        case "$_s" in *.lock) continue ;; esac
        [ -S "$_s" ] && { WAYLAND_DISPLAY=${_s##*/}; export WAYLAND_DISPLAY; break; }
    done
    borrow_env DISPLAY                  # the desktop app draws through X11 (Xwayland)
    borrow_env XDG_CURRENT_DESKTOP
    borrow_env DBUS_SESSION_BUS_ADDRESS || warn "no session bus found — desktop notifications will fail (install the dbus-run-session login fix)"
}
open_terminal() {   # $1 = window title, $2 = shell command — runs with THIS environment (footclient -E)
    if command -v footclient >/dev/null && footclient -E -N -T "$1" sh -c "$2" >/dev/null 2>&1; then return 0; fi
    if command -v foot >/dev/null; then setsid -f foot -T "$1" sh -c "$2" >/dev/null 2>&1; return 0; fi
    if command -v qterminal >/dev/null; then setsid -f qterminal -e sh -c "$2" >/dev/null 2>&1; return 0; fi
    return 1
}

cmd_desktop() {   # start the SimpleX desktop inside the graphical session (notifications work)
    pgrep -x simplex-desktop >/dev/null && { ok "desktop already running"; return 0; }
    session_env
    mkdir -p "$SIMPLEX_LOG_DIR"; _dl=$SIMPLEX_LOG_DIR/simplex-desktop.log
    printf '\n── %s desktop start\n' "$(date '+%F %T')" >> "$_dl"
    setsid -f flatpak run "$SIMPLEX_FLATPAK_ID" >>"$_dl" 2>&1 </dev/null
    _i=0; while [ $_i -lt 10 ] && ! pgrep -x simplex-desktop >/dev/null; do sleep 1; _i=$((_i+1)); done
    pgrep -x simplex-desktop >/dev/null && ok "desktop started" \
        || { warn "desktop did not start — last lines of $_dl:"; tail -n 8 "$_dl" >&2; return 1; }
}

# The Bifrost tile runs this. Safe to run any number of times; never pairs or verifies on its own;
# never prompts here (Bifrost gives no keyboard) — the master password is typed into the window it opens.
cmd_launch() {
    session_env
    [ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ] || die "no graphical session found"
    _self=$(readlink -f "$0")
    _hold='echo; printf "Press Enter to close this window… "; read _'
    if alive "$S"; then
        ok "core already running"
    elif pgrep -f "nexus-simplex-cli\\.sh'? (start|init)" >/dev/null; then   # also the window's own sh -c line
        info "a SimpleX unlock/setup window is already open — finish or close it, then click again"
    elif db_exists; then
        if open_terminal "SimpleX core — unlock" "$(q "$_self") start; $_hold"; then
            if [ "$SIMPLEX_KEY_SOURCE" = keepassxc ]; then ok "unlock window opened — type your KeePassXC master password there"
            else ok "unlock window opened (key from $SIMPLEX_KEY_SOURCE)"; fi
        else warn "no terminal found — run: $PROG start"; fi
    else
        if open_terminal "SimpleX core — first-time setup" \
            "printf 'No SimpleX core yet.\nThe name contacts will see: '; read n; if [ -n \"\$n\" ]; then $(q "$_self") init \"\$n\" && $(q "$_self") start; fi; $_hold"; then
            ok "first-time setup window opened"
        else warn "no terminal found — run: $PROG init \"<name>\""; fi
    fi
    cmd_desktop
}

cmd_update() {   # [tag]  — download the official release, verify SHA-256 twice, archive the old binary
    for _t in curl jq sha256sum; do command -v "$_t" >/dev/null || die "$_t missing"; done
    _url="https://api.github.com/repos/$SIMPLEX_GH_REPO/releases/${1:+tags/}${1:-latest}"
    _tmp=$(mktemp -d) || die "mktemp failed"
    trap 'rm -rf "$_tmp"' EXIT
    info "release info: $_url"
    curl -fsSL -o "$_tmp/release.json" "$_url" || die "could not fetch release info"
    _tag=$(jq -r .tag_name "$_tmp/release.json")
    _dl=$(jq -r --arg n "$SIMPLEX_ASSET" '.assets[] | select(.name==$n) | .browser_download_url' "$_tmp/release.json")
    _d1=$(jq -r --arg n "$SIMPLEX_ASSET" '.assets[] | select(.name==$n) | .digest // empty' "$_tmp/release.json" | sed 's/^sha256://')
    _d2=$(jq -r .body "$_tmp/release.json" | tr -d '\r' | grep -F "($SIMPLEX_ASSET)=" | grep -oE '[0-9a-f]{64}' | head -1)   # notes: SHA2-256(<asset>)= <hash>
    [ -n "$_dl" ] || die "release $_tag has no asset $SIMPLEX_ASSET"
    [ -n "$_d1$_d2" ] || die "release $_tag publishes no SHA-256 for $SIMPLEX_ASSET — refusing"
    if [ -x "$SIMPLEX_CLI_BIN" ]; then
        _cur=$(sha256sum "$SIMPLEX_CLI_BIN" | cut -d' ' -f1)
        [ "$_cur" = "${_d1:-$_d2}" ] && { ok "already on $_tag ($(cli_version))"; return 0; }
    fi
    info "downloading $SIMPLEX_ASSET ($_tag)…"
    curl -fsSL -o "$_tmp/$SIMPLEX_ASSET" "$_dl" || die "download failed"
    _got=$(sha256sum "$_tmp/$SIMPLEX_ASSET" | cut -d' ' -f1)
    [ -z "$_d1" ] || [ "$_got" = "$_d1" ] || die "SHA-256 mismatch with GitHub's digest — NOT installed"
    [ -z "$_d2" ] || [ "$_got" = "$_d2" ] || die "SHA-256 mismatch with the release notes — NOT installed"
    ok "SHA-256 verified ($(printf '%s' "$_got" | cut -c1-16)…) against ${_d1:+GitHub digest}${_d1:+${_d2:+ + }}${_d2:+release notes}"
    if [ -x "$SIMPLEX_CLI_BIN" ]; then
        mkdir -p "$SIMPLEX_ARCHIVE_DIR"
        # name = reported version + the file's own hash: releases can report the same version (7.1.6 and 7.1.7
        # both say v7.1.6.0), so the hash keeps every archived binary unique — nothing is ever overwritten
        _old="$SIMPLEX_ARCHIVE_DIR/simplex-chat-$(cli_version | tr -c 'A-Za-z0-9.\n' '_')-$(sha256sum "$SIMPLEX_CLI_BIN" | cut -c1-12)"
        if [ -e "$_old" ]; then info "old binary already archived: $_old"
        else cp -p "$SIMPLEX_CLI_BIN" "$_old" && info "old binary archived: $_old"; fi
    fi
    mkdir -p "${SIMPLEX_CLI_BIN%/*}"
    install -m 755 "$_tmp/$SIMPLEX_ASSET" "$SIMPLEX_CLI_BIN" || die "install failed"
    ok "installed $_tag → $SIMPLEX_CLI_BIN ($(cli_version))"
    alive "$S" && warn "the core still runs the old binary — $PROG stop && $PROG start"
}

cmd_help() {
    cat <<EOF
${C_B}$PROG${C_OFF} — NeXuS Simple-X-CLI: the SimpleX core, headless, inside the SimpleX Flatpak runtime

  init "<name>"   first time only: create the core's profile + encrypt its database (key from KeePassXC)
  start           start the core over Tor (asks for your KeePassXC master password)
  stop            stop the core cleanly
  status          CLI/desktop versions, database, key source, Tor, core, links
  attach          open the core's chat screen (detach: tmux prefix, then d)
  tail [N]        last N lines of the core's screen
  send "/cmd"     run one SimpleX command on the core and show the answer
  pair [png]      link the desktop: decode the QR from the newest screenshot → connect → show session code
  verify          after comparing the session code with the desktop: confirm the link
  links           list linked desktops      unlink <id>   remove one
  launch          what the Bifrost tile runs: unlock window for the core (if down) + the desktop
  desktop         start the SimpleX desktop inside the graphical session (working notifications)
  update [tag]    install the official CLI release (SHA-256 checked twice; old binary archived)
  version         CLI version

Settings (env or $SIMPLEX_CONF): SIMPLEX_DATA_DIR, SIMPLEX_KEY_SOURCE=keepassxc|file, SIMPLEX_KDBX,
SIMPLEX_KDBX_KEYFILE, SIMPLEX_KDBX_ENTRY, SIMPLEX_SOCKS (empty = no Tor), SIMPLEX_ALLOW_NO_TOR=1 …
More: nexus-simplex-cli.help.md · README.md (next to this script)
EOF
}

case "${1:-help}" in
    init)    shift; cmd_init "$@" ;;
    start)   cmd_start ;;
    stop)    cmd_stop ;;
    status)  cmd_status ;;
    attach)  cmd_attach ;;
    tail)    shift; cmd_tail "$@" ;;
    send)    shift; cmd_send "$@" ;;
    pair)    shift; cmd_pair "$@" ;;
    verify)  cmd_verify ;;
    links)   cmd_links ;;
    unlink)  shift; cmd_unlink "$@" ;;
    desktop) cmd_desktop ;;
    launch)  cmd_launch ;;
    update)  shift; cmd_update "$@" ;;
    version) check_basics; cli_version ;;
    help|-h|--help) cmd_help ;;
    *) die "unknown command: $1 — $PROG help" ;;
esac
