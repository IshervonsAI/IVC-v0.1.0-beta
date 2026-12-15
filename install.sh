#!/usr/bin/env bash
# IshervonsAI VC - one-command installer for macOS and Linux.
#
# Install (public repository, no key):
#   curl -fsSL https://raw.githubusercontent.com/IshervonsAI/IVC/main/install.sh | bash
#
# Optional private mode (IVC_REPO + IVC_TOKEN, a read-only fine-grained key) is
# still supported for a private distribution repository.
#
# What it does, in order (every step prints what it is doing):
#   1. Checks your computer (macOS or Linux, Intel/AMD or ARM).
#   2. Installs what the platform needs if it is missing: Git, Node.js 22+,
#      Python 3 and uv. On macOS this uses Homebrew; on Linux your package
#      manager (it may ask for your password once). Node.js is installed into
#      your home folder if the system one is too old - no password needed.
#   3. Downloads the platform for your computer from GitHub Releases and
#      checks it against the published SHA-256 checksums.
#   4. Runs the platform installer (36 stages: AI tools, skills, MCP servers,
#      browser runtime, voice, compliance catalogue, smoke tests).
#   5. Starts the platform in the background and makes it start at login.
#   6. Opens http://127.0.0.1:5000 in your browser.
#
# Options (put them after "bash -s --" when piping, e.g. ... | bash -s -- --no-start):
#   --no-prereqs   do not install Git/Node/Python/uv (you manage them)
#   --no-start     install only; do not start or register at login
#   --uninstall    stop the platform and remove login start-up (keeps your projects)
#   --purge        with --uninstall, also delete the platform folder and all projects
#   IVC_EXISTING=keep|fresh  when IVC is already installed: keep it and upgrade (the
#                  default), or remove it completely first and install fresh. Without
#                  it the installer asks; with no keyboard (piped, scheduled) it keeps.
#   --rollback     go back to the version installed before the last update
#
# Environment overrides:
#   IVC_REPO          owner/repo on GitHub (default below)
#   IVC_TOKEN         read-only access key for a private repository
#   IVC_TEAM          1 = team server: several people sign in (trusted network only)
#   IVC_DOWNLOAD_ONLY 1 = download and verify the files, then stop
#   IVC_VERSION       a release tag such as v1.2.0 (default: latest)
#   IVC_ROOT          install folder (default: ~/.IshervonsAI/ivc)
#   IVC_PORT          web port (default: 5000)
#   IVC_DOWNLOAD_BASE a mirror serving the release files (testing/offline)

set -euo pipefail

REPO="${IVC_REPO:-IshervonsAI/IVC}"
VERSION="${IVC_VERSION:-latest}"
ROOT="${IVC_ROOT:-$HOME/.IshervonsAI/ivc}"
PORT="${IVC_PORT:-5000}"
TOKEN="${IVC_TOKEN:-}"
API_BASE="${IVC_API_BASE:-https://api.github.com}"
BIN="$ROOT/bin"
PORT_FILE="$ROOT/port.txt"
# Team mode is remembered, so an update (ivc update) keeps a team server a team server.
# IVC_TEAM=0 switches it back to one person.
MODE_FILE="$ROOT/mode.txt"
if [ -z "${IVC_TEAM:-}" ] && [ -f "$MODE_FILE" ] && grep -qx team "$MODE_FILE"; then IVC_TEAM=1; TEAM_FROM_FILE=1; fi
# An earlier install on this computer may have had to move to another port.
if [ -z "${IVC_PORT:-}" ] && [ -f "$PORT_FILE" ]; then
  saved="$(tr -cd '0-9' < "$PORT_FILE" || true)"
  [ -n "$saved" ] && PORT="$saved"
fi
NODE_MIN=22

DO_PREREQS=1 DO_START=1 UNINSTALL=0 PURGE=0 ROLLBACK=0
for a in "$@"; do
  case "$a" in
    --no-prereqs) DO_PREREQS=0 ;;
    --no-start) DO_START=0 ;;
    --uninstall) UNINSTALL=1 ;;
    --purge) PURGE=1 ;;
    --rollback) ROLLBACK=1 ;;
    -h|--help) if [ -f "$0" ]; then sed -n '2,/^set -euo pipefail/p' "$0" | sed '$d'; else echo "Options: --no-prereqs --no-start --uninstall --purge (see the top of install.sh)"; fi; exit 0 ;;
    *) echo "Unknown option: $a" >&2; exit 2 ;;
  esac
done

say()  { printf '\n\033[1;36m==>\033[0m \033[1m%s\033[0m\n' "$*"; }
info() { printf '    %s\n' "$*"; }
warn() { printf '    \033[33mWARNING:\033[0m %s\n' "$*" >&2; }
die()  { printf '\n\033[31mSTOPPED:\033[0m %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

OS="$(uname -s)"
case "$OS" in
  Darwin) OS=darwin ;;
  Linux)  OS=linux ;;
  *) die "This installer supports macOS and Linux. On Windows use install.ps1 (see the README)." ;;
esac
ARCH="$(uname -m)"
case "$ARCH" in
  x86_64|amd64) ARCH=amd64 ;;
  arm64|aarch64) ARCH=arm64 ;;
  *) die "Unsupported processor '$ARCH'. Supported: x86_64 (Intel/AMD) and arm64 (Apple Silicon, ARM)." ;;
esac
if [ "$OS" = darwin ] && [ "$ARCH" = amd64 ] && [ "$(sysctl -in sysctl.proc_translated 2>/dev/null || echo 0)" = 1 ]; then
  ARCH=arm64 # an Intel-mode (Rosetta) terminal on an Apple Silicon Mac: install the native build
fi
have curl || die "This computer does not have the 'curl' tool, which the installer needs. On Ubuntu or Debian type:  sudo apt install curl   then run the install command again."
case "$PORT" in ''|*[!0-9]*) die "IVC_PORT must be a number (for example 5000). It is '$PORT'." ;; esac

SERVICE_LABEL="ai.ivc.vibecoder"
LAUNCHD_PLIST="$HOME/Library/LaunchAgents/$SERVICE_LABEL.plist"
SYSTEMD_UNIT="$HOME/.config/systemd/user/ivc.service"
XDG_AUTOSTART="$HOME/.config/autostart/ivc.desktop"
PROFILE_MARK="# IshervonsAI VC PATH"

stop_service() {
  if [ "$OS" = darwin ]; then
    launchctl bootout "gui/$(id -u)/$SERVICE_LABEL" >/dev/null 2>&1 || launchctl unload "$LAUNCHD_PLIST" >/dev/null 2>&1 || true
    # macOS needs a moment to let the old job go before a new one can be registered.
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      launchctl print "gui/$(id -u)/$SERVICE_LABEL" >/dev/null 2>&1 || break
      sleep 1
    done
  else
    if have systemctl && systemctl --user show-environment >/dev/null 2>&1; then
      systemctl --user disable --now ivc.service >/dev/null 2>&1 || true
    fi
  fi
  pkill -f "$ROOT/PlatformEngine/Orchestrator/ivc serve" >/dev/null 2>&1 || true
  # The platform starts its own AI gateway (OmniRoute, port 20128), which keeps
  # running after the platform stops. Stop it too: a gateway left over from an
  # earlier install would refuse the new install's password.
  # The [e] stops this pattern matching the installer's own command line (when
  # run from the one-line command the whole script text is on that line).
  pkill -f "omnirout[e] serve --port 20128" >/dev/null 2>&1 || true
  pkill -f "^omniroute \(v" >/dev/null 2>&1 || true
}

# The IVC program itself knows everything it installed (its install record), so a
# version that has `ivc uninstall` does the removal; older versions use the steps below.
# (The help text is read whole first: `grep -q` stopping early would cut the program off under pipefail.)
ivc_can_uninstall() { [ -x "$BIN/ivc" ] || return 1; _h="$("$BIN/ivc" uninstall -h 2>&1 || true)"; case "$_h" in *-mode*) return 0 ;; esac; return 1; }
# Only ever delete a folder that really is an IshervonsAI install folder.
guard_root() {
  _r="${ROOT%/}"; while [ "${_r%/}" != "$_r" ]; do _r="${_r%/}"; done
  case "$_r" in ''|/|"$HOME"|"${HOME%/}"|*/.IshervonsAI) die "Refusing to delete '$ROOT': that is not an IshervonsAI install folder." ;; esac
  if [ ! -d "$ROOT/PlatformEngine" ] && [ ! -x "$ROOT/bin/ivc" ]; then
    die "Refusing to delete '$ROOT': it does not look like an IshervonsAI install folder (nothing was deleted)."
  fi
}

if [ "$UNINSTALL" = 1 ]; then
  say "Uninstalling IshervonsAI VC"
  if ivc_can_uninstall; then
    _m=app; [ "$PURGE" = 1 ] && _m=everything
    _cp="${TMPDIR:-/tmp}/ivc-uninstall.$$"; cp -p "$BIN/ivc" "$_cp"
    if "$_cp" uninstall -mode "$_m" -yes -root "$ROOT"; then
      rm -f "$_cp"
      [ "$PURGE" = 1 ] || info "To delete everything, run again with: --uninstall --purge"
      exit 0
    fi
    rm -f "$_cp"
    warn "The IVC remover stopped early; finishing with the installer's own steps."
  fi
  stop_service
  rm -f "$LAUNCHD_PLIST" "$SYSTEMD_UNIT" "$XDG_AUTOSTART"
  have systemctl && systemctl --user daemon-reload >/dev/null 2>&1 || true
  for rc in "$HOME/.profile" "$HOME/.bashrc" "$HOME/.zshrc"; do
    [ -f "$rc" ] || continue
    # Portable (BSD and GNU): drop the marker line and the PATH line after it.
    awk -v m="$PROFILE_MARK" 'skip { skip = 0; next } index($0, m) { skip = 1; next } { print }' "$rc" > "$rc.ishtmp" \
      && cat "$rc.ishtmp" > "$rc" && rm -f "$rc.ishtmp"
  done
  if [ "$PURGE" = 1 ]; then
    # Only ever delete a folder that really is an IshervonsAI install folder.
    case "$ROOT" in ''|/|"$HOME"|"$HOME/"|*/.IshervonsAI|*/.IshervonsAI/) die "Refusing to delete '$ROOT': that is not an IshervonsAI install folder." ;; esac
    if [ ! -d "$ROOT/PlatformEngine" ] && [ ! -x "$ROOT/bin/ivc" ]; then
      die "Refusing to delete '$ROOT': it does not look like an IshervonsAI install folder (nothing was deleted)."
    fi
    rm -rf "$ROOT"
    info "Deleted $ROOT (platform and projects)."
  else
    # The private tools (Git is the system's; Node.js, uv, Python are ours) and the
    # kept previous version go too; projects and settings stay.
    rm -rf "$ROOT/runtime" "$ROOT/previous"
    info "Stopped, removed start-up and the private tools. Your projects are still in $ROOT/Projects."
    info "To delete everything, run again with: --uninstall --purge"
  fi
  exit 0
fi

if [ "$ROLLBACK" = 1 ]; then
  say "Going back to the previous IshervonsAI VC version"
  [ -x "$ROOT/previous/ivc" ] || die "There is no previous version to go back to (it is kept from the second install or update onwards)."
  stop_service
  install -m 0755 "$ROOT/previous/ivc" "$BIN/ivc"
  [ -f "$ROOT/previous/ivc-installer" ] && install -m 0755 "$ROOT/previous/ivc-installer" "$BIN/ivc-installer"
  if [ -d "$ROOT/PlatformEngine/Orchestrator" ]; then install -m 0755 "$ROOT/previous/ivc" "$ROOT/PlatformEngine/Orchestrator/ivc"; fi
  if [ "$OS" = darwin ] && [ -f "$LAUNCHD_PLIST" ]; then launchctl bootstrap "gui/$(id -u)" "$LAUNCHD_PLIST" 2>/dev/null || launchctl load "$LAUNCHD_PLIST" 2>/dev/null || true
  elif have systemctl && [ -f "$SYSTEMD_UNIT" ]; then systemctl --user enable --now ivc.service >/dev/null 2>&1 || true
  else info "Start it again with the Start shortcut or by logging out and in."; fi
  info "Now running: $("$BIN/ivc" version)"
  exit 0
fi

# --- an earlier installation ---------------------------------------------------
# Ask whether to keep it (upgrade: projects, settings and keys stay) or to remove
# it completely and install fresh. `ivc update` and IshervonsAI Doctor keep it.
if [ -x "$BIN/ivc" ] || [ -d "$ROOT/PlatformEngine" ]; then
  _choice="$(printf '%s' "${IVC_EXISTING:-}" | tr '[:upper:]' '[:lower:]')"
  if [ -z "$_choice" ] && { : </dev/tty; } 2>/dev/null; then
    _old="$("$BIN/ivc" version 2>/dev/null | head -n 1 || true)"
    {
      say "IshervonsAI VC is already installed on this computer${_old:+ ($_old)}"
      info "1) Keep it and upgrade. Your projects, settings and keys stay. (recommended)"
      info "2) Remove it completely and install fresh. This deletes IVC, the tools it installed,"
      info "   ALL your projects and apps, and what IVC has learned."
      printf '    Type 1 or 2 and press Enter [1]: '
    } >/dev/tty 2>&1
    _ans=""; read -r _ans </dev/tty || _ans=""
    case "$_ans" in
      2)
        printf '    This cannot be undone. Type DELETE EVERYTHING to confirm: ' >/dev/tty
        _c=""; read -r _c </dev/tty || _c=""
        if [ "$_c" = "DELETE EVERYTHING" ]; then _choice=fresh; else info "Not confirmed: keeping your installation and upgrading."; _choice=keep; fi ;;
      *) _choice=keep ;;
    esac
  fi
  case "$_choice" in
    fresh)
      say "Removing the earlier installation completely"
      if ivc_can_uninstall; then
        _cp="${TMPDIR:-/tmp}/ivc-uninstall.$$"; cp -p "$BIN/ivc" "$_cp"
        "$_cp" uninstall -mode everything -yes -root "$ROOT" || warn "The IVC remover stopped early; finishing with the installer's own steps."
        rm -f "$_cp"
      fi
      if [ -e "$ROOT" ]; then
        stop_service
        rm -f "$LAUNCHD_PLIST" "$SYSTEMD_UNIT" "$XDG_AUTOSTART"
        guard_root
        rm -rf "$ROOT"
      fi
      mkdir -p "$BIN"
      # A fresh install starts from the defaults, not the removed install's port and mode.
      [ -z "${IVC_PORT:-}" ] && PORT=5000
      [ "${TEAM_FROM_FILE:-0}" = 1 ] && unset IVC_TEAM
      info "Removed. Installing fresh."
      ;;
    *) info "Keeping your installation: upgrading it. Projects, settings and keys stay." ;;
  esac
fi

# --- web port ----------------------------------------------------------------
# Port 5000 is taken on many computers (on a Mac by AirPlay Receiver). If it
# is, move to a free one and remember it, rather than fail at the very end.
# (--noproxy: a proxy setting must never be asked about this computer's own address.)
port_is_ours() { curl --noproxy '*' -sS -m 3 "http://127.0.0.1:$1/api/health" 2>/dev/null | grep -q '"auditChain"'; }
port_busy() { local rc=0; curl --noproxy '*' -s -o /dev/null -m 3 "http://127.0.0.1:$1/" 2>/dev/null || rc=$?; [ "$rc" != 7 ]; }
choose_port() {
  [ -z "${IVC_PORT:-}" ] || return 0   # chosen by the person: respect it
  local wanted="$PORT" p
  for p in "$wanted" 5050 5080 8787 8899; do
    if port_is_ours "$p" || ! port_busy "$p"; then
      if [ "$p" != "$wanted" ]; then
        warn "Port $wanted is already used by another program on this computer (on a Mac this is usually AirPlay Receiver). Using port $p instead."
      fi
      PORT="$p"; return 0
    fi
  done
  die "Ports $wanted, 5050, 5080, 8787 and 8899 are all in use on this computer. Close the program using one of them, or choose a port: put IVC_PORT=<number> in front of the install command."
}
choose_port
# Team server: people sign in with their own email and password.
if [ "${IVC_TEAM:-0}" = 1 ]; then SERVE_ARGS="serve -mode cloud -port $PORT"; else SERVE_ARGS="serve -port $PORT"; fi

say "IshervonsAI VC installer ($OS/$ARCH)"
info "Install folder : $ROOT"
info "Web address    : http://127.0.0.1:$PORT"
info "Release        : $REPO ($VERSION)"

# --- 0. release metadata ------------------------------------------------------
# The checksum list (SHA256SUMS) is trusted only after its signature checks out
# against the IshervonsAI public key built into this installer. It also lists
# PREREQS.txt: the exact versions and checksums of Git, Node.js and uv this
# release was tested with, so every install of a release gets the same tools.

PRIVATE=0
if [ -n "${IVC_DOWNLOAD_BASE:-}" ]; then
  DL="${IVC_DOWNLOAD_BASE%/}"
elif [ -n "$TOKEN" ]; then
  PRIVATE=1; DL="private repository $REPO"
elif [ "$VERSION" = latest ]; then
  DL="https://github.com/$REPO/releases/latest/download"
else
  DL="https://github.com/$REPO/releases/download/$VERSION"
fi


mkdir -p "$BIN"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# gh_get URL ACCEPT OUT - one authenticated request to GitHub; prints the HTTP
# status. curl does not forward the key when GitHub redirects the download to
# its file store, which is what that store requires.
# The key is handed to curl on its standard input, not as an argument, so it
# does not show in the list of running programs.
gh_get() {
  printf 'header = "Authorization: Bearer %s"\n' "$TOKEN" \
    | curl -sS -L -K - -o "$3" -w '%{http_code}' -H "Accept: $2" "$1" 2>/dev/null || true
}

# load_release - read the list of files in the release from a private repository.
load_release() {
  local rel code
  if [ "$VERSION" = latest ]; then rel="$API_BASE/repos/$REPO/releases/latest"
  else rel="$API_BASE/repos/$REPO/releases/tags/$VERSION"; fi
  code="$(gh_get "$rel" "application/vnd.github+json" "$TMP/release.json")"
  case "$code" in
    200) ;;
    401) die "Your access key was not accepted. It may have expired or been switched off. Copy the install command again from github.com/IshervonsAI/IVC." ;;
    403) die "GitHub refused the request (code 403). Wait an hour and run the command again. If it keeps happening, copy the install command again from github.com/IshervonsAI/IVC." ;;
    404) die "The download was not found. Either the install command is incomplete, or no version has been published yet. Copy the install command again from github.com/IshervonsAI/IVC." ;;
    *)   die "Could not reach GitHub (code ${code:-none}). Check your internet connection and run the command again." ;;
  esac
  # One line per file: name <TAB> download address. Works whether GitHub sends
  # the list on many lines or on one, and whatever order the fields are in.
  tr ',' '\n' < "$TMP/release.json" | awk '
    /"url":[ \t]*"[^"]*\/releases\/assets\/[0-9]+"/ {
      if (match($0, /http[^"]*\/releases\/assets\/[0-9]+/)) u[++nu] = substr($0, RSTART, RLENGTH)
    }
    /"browser_download_url":[ \t]*"/ {
      x = $0; sub(/^.*"browser_download_url":[ \t]*"/, "", x); sub(/".*$/, "", x); sub(/.*\//, "", x); n[++nn] = x
    }
    END { if (nu == 0 || nu != nn) exit 3; for (i = 1; i <= nu; i++) print n[i] "\t" u[i] }
  ' > "$TMP/assets.tsv" || die "The list of files from GitHub could not be read. Run the command again; if it happens again, report it at github.com/IshervonsAI/IVC/issues."
}

# fetch NAME OUT - download one release file, from whichever source applies.
fetch() {
  if [ "$PRIVATE" = 1 ]; then
    local url code
    url="$(awk -F'\t' -v f="$1" '$1 == f { print $2; exit }' "$TMP/assets.tsv")"
    [ -n "$url" ] || return 4
    code="$(gh_get "$url" "application/octet-stream" "$2")"
    [ "$code" = 200 ]
  else
    curl -fsSL "$DL/$1" -o "$2"
  fi
}


# The release signing public key (put in when the release is built).
RELEASE_PUBKEY_PEM='-----BEGIN PUBLIC KEY-----
MIIBojANBgkqhkiG9w0BAQEFAAOCAY8AMIIBigKCAYEA1OPqFaSviCcUKPlOsihR
sZoDD9vJdXTD10SJVYf2CCJ0kPE3Fb07hxq2bJPlWpeOrkj6iGPXgJoPIWqvJena
n7+3bkQEJzmNX79NRQWAdc0at0vmCrETB+U2oYpyPxo59F+HvDJbxAXu4/H7qwwL
THkh+BllVADVoP61VPhgLU2SCCst5txTS5RLieSDcGKQrj+J2GU8GGfkKenoVeXA
X8GYGX24XMgOjMTXtM4HyWPZB0C/hO94h179RNpKyDzrzzy7NumTZE1SDwTpOnSm
6Ghuu62sG1kERHdoRq67Wsvb3XiYdFK6XJwbxFJlgARmTvrG9ai0Ie3GWoKH5qtz
chZJy9TknScMcn0lT7BMy6z4alTBrUtlHg2ltxuNCTotz40Nw6dVUFAQtfL5kkZA
VHmqhn5sDImQgfmqpPs8PISW/YmrKD/YtDAhoydKUJLBwmgBmu8zWJbSb91cpdy0
FoSOo4yvDzhlQlgxFnjzWW8DcEpTE+bbAmsfe3ocsdzPAgMBAAE=
-----END PUBLIC KEY-----'

# sum_of NAME - the checksum SHA256SUMS lists for NAME.
sum_of() { awk -v f="$1" '$2==f || $2=="*"f {print $1}' "$TMP/SHA256SUMS"; }

META_DONE=0
load_meta() {
  [ "$META_DONE" = 1 ] && return 0
  if [ "$PRIVATE" = 1 ]; then load_release; fi
  fetch SHA256SUMS "$TMP/SHA256SUMS" || die "Could not download the checksum list (SHA256SUMS) from $DL. Check the internet connection; if it works, no version has been published yet."
  local pub="$TMP/release.pub"
  if [ -n "${IVC_RELEASE_PUBKEY_FILE:-}" ]; then
    cp "$IVC_RELEASE_PUBKEY_FILE" "$pub"
  else
    case "$RELEASE_PUBKEY_PEM" in
      *@@IVC_RELEASE*)
        [ "${IVC_ALLOW_UNSIGNED:-0}" = 1 ] || die "This copy of the installer has no release signing key (it is a development copy). Use the install command from github.com/IshervonsAI/IVC."
        pub="" ;;
      *) printf '%s\n' "$RELEASE_PUBKEY_PEM" > "$pub" ;;
    esac
  fi
  if [ -n "$pub" ]; then
    have openssl || die "The 'openssl' tool is needed to check the release signature. Ubuntu/Debian: sudo apt install openssl   Fedora: sudo dnf install openssl   Then run the install command again."
    fetch SHA256SUMS.sig "$TMP/SHA256SUMS.sig" || die "Could not download the release signature (SHA256SUMS.sig) from $DL. Run the install command again."
    openssl dgst -sha256 -verify "$pub" -signature "$TMP/SHA256SUMS.sig" "$TMP/SHA256SUMS" >/dev/null 2>&1 \
      || die "The release signature is NOT valid: these files were not published by IshervonsAI, or were changed on the way. Nothing was installed."
    info "Release signature verified (IshervonsAI)"
  else
    warn "Development mode (IVC_ALLOW_UNSIGNED=1): the release signature was not checked."
  fi
  : > "$TMP/PREREQS.txt"
  local want; want="$(sum_of PREREQS.txt)"
  if [ -n "$want" ]; then
    fetch PREREQS.txt "$TMP/PREREQS.txt" || die "Could not download PREREQS.txt from $DL. Run the install command again."
    [ "$(sha256_of "$TMP/PREREQS.txt")" = "$want" ] || die "PREREQS.txt does not match the signed checksum list. Nothing was installed."
  fi
  META_DONE=1
}

# pinned NAME - "version url sha256" for this computer from PREREQS.txt, or nothing.
# PREREQS.txt lines: name os arch version url sha256   (os/arch may be "*")
pinned() {
  awk -v n="$1" -v o="$OS" -v a="$ARCH" '$1==n && ($2==o || $2=="*") && ($3==a || $3=="*") {print $4, $5, $6; exit}' "$TMP/PREREQS.txt"
}

# get_file URL OUT - download with three tries.
get_file() {
  local i
  for i in 1 2 3; do
    curl -fsSL --retry 2 --connect-timeout 30 "$1" -o "$2" && return 0
    [ "$i" = 3 ] || { info "Download failed, trying again ($i of 3)"; sleep $((5 * i)); }
  done
  return 1
}

# --- 1. prerequisites --------------------------------------------------------

node_major() { node --version 2>/dev/null | sed -E 's/^v([0-9]+).*/\1/' || echo 0; }
# node_ok: the AI gateway (OmniRoute 3.8.52) runs only on Node.js 22.22.2+ of
# the 22.x line or on 24 and newer, so an older 22.x is replaced too.
node_ok() {
  local v maj min pat
  v="$(node --version 2>/dev/null | sed -E 's/^v//')" || return 1
  IFS=. read -r maj min pat <<EOF_V
$v
EOF_V
  case "$maj$min$pat" in *[!0-9]*|'') return 1 ;; esac
  [ "$maj" -ge 24 ] && return 0
  [ "$maj" -eq 22 ] && { [ "$min" -gt 22 ] || { [ "$min" -eq 22 ] && [ "$pat" -ge 2 ]; }; } && return 0
  return 1
}

SUDO=""
if [ "$(id -u)" != 0 ] && have sudo; then SUDO="sudo"; fi

install_pkgs_linux() {
  # $@: package names common to the distribution families below
  if have apt-get; then
    $SUDO apt-get update -y && $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y "$@"
  elif have dnf; then $SUDO dnf install -y "$@"
  elif have yum; then $SUDO yum install -y "$@"
  elif have pacman; then $SUDO pacman -Sy --noconfirm "$@"
  elif have zypper; then $SUDO zypper --non-interactive install "$@"
  elif have apk; then $SUDO apk add "$@"
  else return 1
  fi
}

NODE_BASE="${IVC_NODE_DIST:-https://nodejs.org/dist/latest-v${NODE_MIN}.x}"
GH_DL="${IVC_PREREQ_GITHUB_DL:-https://github.com}"

# unpack_verified URL SHA256 DEST - download, check, unpack a .tar.gz into DEST
# (its single top folder becomes DEST). Nothing is changed if the check fails.
unpack_verified() {
  local tmp; tmp="$(mktemp -d)"
  get_file "$1" "$tmp/a.tgz" || { rm -rf "$tmp"; die "Could not download $1. Check the internet connection (or company proxy), then run the install command again."; }
  local got; got="$(sha256_of "$tmp/a.tgz")"
  [ "$got" = "$2" ] || { rm -rf "$tmp"; die "$(basename "$1") failed its checksum (expected $2, got $got). The download is damaged or was changed; nothing was installed."; }
  mkdir -p "$tmp/x" && tar -xzf "$tmp/a.tgz" -C "$tmp/x" || { rm -rf "$tmp"; die "Could not unpack $(basename "$1")."; }
  local top; top="$(find "$tmp/x" -mindepth 1 -maxdepth 1 | head -1)"
  rm -rf "$3"; mkdir -p "$(dirname "$3")"; mv "$top" "$3"; rm -rf "$tmp"
}

install_node_userland() {
  # Official Node.js build into ~/.IshervonsAI/ivc/runtime/node - no password.
  local nodearch="$ARCH"; [ "$nodearch" = amd64 ] && nodearch=x64
  local p v url sum
  p="$(pinned node)"
  if [ -n "$p" ]; then
    read -r v url sum <<EOF_P
$p
EOF_P
  else
    local sums file
    sums="$(curl -fsSL --retry 2 "$NODE_BASE/SHASUMS256.txt")" || die "Could not reach $NODE_BASE. Check the internet connection, then run the install command again."
    file="$(printf '%s\n' "$sums" | awk '{print $2}' | grep -E "^node-v[0-9.]+-${OS}-${nodearch}\.tar\.gz$" | head -1 || true)"
    [ -n "$file" ] || die "Could not find a Node.js $NODE_MIN build for $OS-$nodearch at $NODE_BASE."
    sum="$(printf '%s\n' "$sums" | awk -v f="$file" '$2==f{print $1}')"; url="$NODE_BASE/$file"; v="${file#node-}"; v="${v%%-*}"
  fi
  info "Node.js $v -> $ROOT/runtime/node"
  unpack_verified "$url" "$sum" "$ROOT/runtime/node"
  export PATH="$ROOT/runtime/node/bin:$PATH"
}

# uv (Python tool runner) into the product folder. On Linux the fully static
# (musl) build is used, so it runs on every distribution.
install_uv_userland() {
  local target p v url sum
  case "$OS-$ARCH" in
    linux-amd64) target=x86_64-unknown-linux-musl ;;  linux-arm64) target=aarch64-unknown-linux-musl ;;
    darwin-amd64) target=x86_64-apple-darwin ;;        darwin-arm64) target=aarch64-apple-darwin ;;
  esac
  p="$(pinned uv)"
  if [ -n "$p" ]; then
    read -r v url sum <<EOF_P
$p
EOF_P
  else
    v=latest; url="$GH_DL/astral-sh/uv/releases/latest/download/uv-$target.tar.gz"
    sum="$(curl -fsSL --retry 2 "$url.sha256" | awk '{print $1}')" || true
    [ -n "$sum" ] || die "Could not read the checksum for uv from $url.sha256. Check the internet connection, then run the install command again."
  fi
  info "uv $v -> $ROOT/runtime/uv"
  unpack_verified "$url" "$sum" "$ROOT/runtime/uv"
  export PATH="$ROOT/runtime/uv:$PATH"
}

# python_ok - a python3 of version 3.9 or newer is on PATH.
python_ok() { python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 9) else 1)' >/dev/null 2>&1; }

# A private Python 3.12 (managed by uv) when the computer has none or an old one;
# python3 in the platform's bin folder then points to it.
install_python_private() {
  info "Python 3.12 (private copy managed by uv) -> $ROOT/runtime/python"
  export UV_PYTHON_INSTALL_DIR="$ROOT/runtime/python"
  uv python install 3.12 >/dev/null 2>&1 || uv python install 3.12 || die "Python 3.12 could not be installed by uv. Check the internet connection, then run the install command again."
  local py; py="$(UV_PYTHON_PREFERENCE=only-managed uv python find --no-project 3.12 2>/dev/null)"
  [ -n "$py" ] && [ -x "$py" ] || die "Python 3.12 was installed but could not be found. Run the install command again."
  mkdir -p "$BIN"; ln -sf "$py" "$BIN/python3"; ln -sf "$py" "$BIN/python"
  export PATH="$BIN:$PATH"
}

sha256_of() {
  if have sha256sum; then sha256sum "$1" | awk '{print $1}'
  else shasum -a 256 "$1" | awk '{print $1}'
  fi
}

if [ "$DO_PREREQS" = 1 ]; then
  say "Checking prerequisites (Git, Node.js $NODE_MIN+, Python 3.9+, uv) - missing ones go into the IshervonsAI folder, no password needed for them"
  have curl || die "curl is required to run this installer."
  load_meta
  export PATH="$BIN:$ROOT/runtime/uv:$ROOT/runtime/node/bin:$PATH"
  if [ "$OS" = darwin ]; then
    # macOS ships /usr/bin/git as a stub that only opens an "install developer
    # tools" dialog. Git comes with Apple's Command Line Tools, installed through
    # Apple's own dialog (no Homebrew).
    if ! xcode-select -p >/dev/null 2>&1; then
      info "Git comes with Apple's Command Line Tools. A window opens now: click Install, then Agree."
      info "(It takes 5 to 20 minutes. This installer waits and carries on by itself.)"
      xcode-select --install >/dev/null 2>&1 || true
      _w=0
      until xcode-select -p >/dev/null 2>&1; do
        sleep 10; _w=$((_w + 10))
        [ "$_w" -lt 3600 ] || die "Apple's Command Line Tools are still missing after an hour. Run 'xcode-select --install', finish the dialog, then run this again."
      done
      info "Apple's Command Line Tools are installed."
    fi
  else
    missing=()
    have git || missing+=(git)
    have tar || missing+=(tar)
    if [ "${#missing[@]}" -gt 0 ]; then
      # Git has no official stand-alone build for Linux, so it comes from the
      # system's package manager - the one step that may ask for a password.
      info "Installing: ${missing[*]} from your Linux package manager (your password may be requested once)"
      install_pkgs_linux "${missing[@]}" || die "Could not install ${missing[*]}. Install them with your package manager (for example: sudo apt install ${missing[*]}) and run this again."
    fi
    if ! have cc || ! have make; then
      warn "No C compiler (cc/make) found. Not needed for normal use: prebuilt parts are used. To enable source builds later: sudo apt install build-essential (or your distribution's equivalent)."
    fi
  fi
  # IVC_FORCE_PRIVATE_TOOLS=1 (used by the release tests) ignores tools already on the computer.
  FORCE="${IVC_FORCE_PRIVATE_TOOLS:-0}"
  if [ "$FORCE" = 1 ] || ! have node || ! node_ok; then
    info "Node.js 22.22.2+ (or 24+) not found (have: $(node --version 2>/dev/null || echo none))"
    install_node_userland
  fi
  { [ "$FORCE" != 1 ] && have uv; } || install_uv_userland
  { [ "$FORCE" != 1 ] && python_ok; } || install_python_private
  info "git $(git --version | awk '{print $3}'), node $(node --version), python $(python3 --version 2>&1 | awk '{print $2}'), uv $(uv --version 2>/dev/null | awk '{print $2}')"
fi

# --- 1b. a place for global npm tools that this user can write ----------------
# A Node.js installed system-wide (for example in /usr) cannot take `npm install -g`
# without administrator rights, which would leave the AI gateway (OmniRoute) uninstalled.
# When the global folder is not writable, global tools go into the product's own folder.
NPM_PREFIX_OVERRIDE=""
if have npm; then
  _pfx="$(npm config get prefix 2>/dev/null || true)"
  if [ -n "$_pfx" ] && ! { mkdir -p "$_pfx/lib/node_modules" 2>/dev/null && [ -w "$_pfx/lib/node_modules" ]; }; then
    NPM_PREFIX_OVERRIDE="$ROOT/runtime/npm-global"
    mkdir -p "$NPM_PREFIX_OVERRIDE/bin" "$NPM_PREFIX_OVERRIDE/lib"
    export NPM_CONFIG_PREFIX="$NPM_PREFIX_OVERRIDE"
    export PATH="$NPM_PREFIX_OVERRIDE/bin:$PATH"
    info "npm's global folder ($_pfx) is not writable by this user; global tools will go into $NPM_PREFIX_OVERRIDE"
  fi
fi

# --- 1c. enough disk? ---------------------------------------------------------
# The full install is about 6.3 GB. Stop early with a clear message instead of
# failing half way with "no space left on device".
if [ "${IVC_SKIP_DISK_CHECK:-0}" != "1" ] && [ "$UNINSTALL" != "1" ]; then
  _probe="$ROOT"; while [ ! -d "$_probe" ] && [ "$_probe" != "/" ]; do _probe="$(dirname "$_probe")"; done
  _free_kb="$(df -Pk "$_probe" 2>/dev/null | awk 'NR==2{print $4}')"
  _need_gb="${IVC_MIN_DISK_GB:-8}"
  if [ -n "$_free_kb" ] && [ "$_free_kb" -lt $(( _need_gb * 1024 * 1024 )) ] 2>/dev/null; then
    die "Not enough free disk space: $(( _free_kb / 1024 / 1024 )) GB free where IshervonsAI installs ($_probe). The install needs about 6.3 GB plus room for your projects (at least $_need_gb GB free). Free some space, or install on another drive with IVC_ROOT=/path, then run this again. To skip this check on purpose: IVC_SKIP_DISK_CHECK=1"
  fi
fi

# --- 2. download -------------------------------------------------------------
say "Downloading the platform"
load_meta
# Keep the version being replaced, so `install.sh --rollback` can bring it back.
if [ -x "$BIN/ivc" ]; then mkdir -p "$ROOT/previous" && cp -p "$BIN/ivc" "$BIN/ivc-installer" "$ROOT/previous/" 2>/dev/null || true; fi
for name in ivc ivc-installer; do
  asset="$name-$OS-$ARCH"
  info "$asset (about 10 MB)"
  fetch "$asset" "$TMP/$asset" || die "Could not download $asset from $DL. Check your internet connection and run the command again."
  want="$(sum_of "$asset")"
  [ -n "$want" ] || die "$asset is not listed in SHA256SUMS."
  got="$(sha256_of "$TMP/$asset")"
  [ "$want" = "$got" ] || die "Checksum mismatch for $asset (expected $want, got $got). The download is corrupt or tampered with; nothing was installed."
  install -m 0755 "$TMP/$asset" "$BIN/$name"
done
if [ "$OS" = darwin ]; then xattr -d com.apple.quarantine "$BIN"/ivc* >/dev/null 2>&1 || true; fi
info "Verified and installed: $("$BIN/ivc" version)"

# Extras: WhatsApp gateway kit, remote-access scripts, guides -> $ROOT/kit
if fetch ivc-extras.tar.gz "$TMP/extras.tar.gz" 2>/dev/null; then
  want="$(awk '$2=="ivc-extras.tar.gz" || $2=="*ivc-extras.tar.gz" {print $1}' "$TMP/SHA256SUMS")"
  if [ -n "$want" ] && [ "$want" = "$(sha256_of "$TMP/extras.tar.gz")" ]; then
    rm -rf "$ROOT/kit" && mkdir -p "$ROOT/kit"
    tar -xzf "$TMP/extras.tar.gz" -C "$ROOT/kit" --strip-components=1
    chmod +x "$ROOT"/kit/*.sh "$ROOT"/kit/deploy/*/*.sh 2>/dev/null || true
    info "Manuals and extras (user manual, WhatsApp kit, remote access): $ROOT/kit"
  else
    warn "extras checksum mismatch; skipped (the platform itself is unaffected)"
  fi
fi

# The key has done its job. Forget it, so that nothing started below (the
# platform installer, the platform itself, the tools it runs) inherits it.
unset IVC_TOKEN
TOKEN=""

if [ "${IVC_DOWNLOAD_ONLY:-0}" = 1 ]; then
  info "Downloaded and verified into $BIN. Stopping here because IVC_DOWNLOAD_ONLY=1."
  exit 0
fi

# PATH for future terminals
for rc in "$HOME/.profile" "$HOME/.bashrc" "$HOME/.zshrc"; do
  # Always write ~/.profile; on a Mac also ~/.zshrc, because the Mac's default
  # shell (zsh) does not read ~/.profile and a new Mac has no ~/.zshrc yet.
  { [ -f "$rc" ] || [ "$rc" = "$HOME/.profile" ] || { [ "$OS" = darwin ] && [ "$rc" = "$HOME/.zshrc" ]; }; } || continue
  grep -q "$PROFILE_MARK" "$rc" 2>/dev/null && continue
  printf '\n%s\nexport PATH="%s:%s/runtime/node/bin:%s/runtime/uv:%s/runtime/npm-global/bin:$HOME/.local/bin:$PATH"\n' "$PROFILE_MARK" "$BIN" "$ROOT" "$ROOT" "$ROOT" >> "$rc"
done
export PATH="$BIN:$PATH"

# --- 3. platform installer ---------------------------------------------------

say "Running the platform installer (36 steps; usually 20 to 40 minutes)"
info "Full log: $ROOT/install.log"
set +e
IVC_ROOT="$ROOT" "$BIN/ivc-installer" -install -profile cloud -root "$ROOT" \
  -binary "$BIN/ivc" -app-url "http://127.0.0.1:$PORT" 2>&1 | tee "$ROOT/install.log"
rc=${PIPESTATUS[0]}
set -e
if [ "$rc" != 0 ]; then
  die "The platform installer stopped (exit $rc). The reason is printed above and saved in $ROOT/install.log. Fix it and run this command again - finished stages are skipped quickly."
fi

printf '%s\n' "$PORT" > "$PORT_FILE"
if [ "${IVC_TEAM:-0}" = 1 ]; then echo team > "$MODE_FILE"; else echo single > "$MODE_FILE"; fi
ENGINE="$ROOT/PlatformEngine/Orchestrator/ivc"
[ -x "$ENGINE" ] || ENGINE="$BIN/ivc"

# --- 4. start + login start-up ----------------------------------------------

if [ "$DO_START" = 1 ]; then
  say "Starting the platform and registering it to start at login"
  stop_service
  mkdir -p "$ROOT/PlatformEngine/Logs"
  if [ "$OS" = darwin ]; then
    mkdir -p "$(dirname "$LAUNCHD_PLIST")"
    cat > "$LAUNCHD_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$SERVICE_LABEL</string>
  <key>ProgramArguments</key><array><string>$ENGINE</string>$(for a in $SERVE_ARGS; do printf '<string>%s</string>' "$a"; done)</array>
  <key>EnvironmentVariables</key><dict>
    <key>IVC_ROOT</key><string>$ROOT</string>
    <key>PATH</key><string>$BIN:$ROOT/runtime/node/bin:$ROOT/runtime/uv:$ROOT/runtime/npm-global/bin:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$ROOT/PlatformEngine/Logs/server.log</string>
  <key>StandardErrorPath</key><string>$ROOT/PlatformEngine/Logs/server.log</string>
</dict></plist>
PLIST
    launchctl bootstrap "gui/$(id -u)" "$LAUNCHD_PLIST" 2>/dev/null \
      || { sleep 3; launchctl bootstrap "gui/$(id -u)" "$LAUNCHD_PLIST" 2>/dev/null; } \
      || launchctl load "$LAUNCHD_PLIST" \
      || die "macOS would not register the start-up item. Restart the Mac and run the install command again."
  elif have systemctl && systemctl --user show-environment >/dev/null 2>&1; then
    mkdir -p "$(dirname "$SYSTEMD_UNIT")"
    NPM_ENV_LINE=""; [ -z "$NPM_PREFIX_OVERRIDE" ] || NPM_ENV_LINE="Environment=NPM_CONFIG_PREFIX=$NPM_PREFIX_OVERRIDE"
    cat > "$SYSTEMD_UNIT" <<UNIT
[Unit]
Description=IshervonsAI VC
After=network-online.target

[Service]
Environment=IVC_ROOT=$ROOT
Environment=PATH=$BIN:$ROOT/runtime/node/bin:$ROOT/runtime/uv:$ROOT/runtime/npm-global/bin:$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin
$NPM_ENV_LINE
ExecStart="$ENGINE" $SERVE_ARGS
Restart=on-failure
RestartSec=5

[Install]
WantedBy=default.target
UNIT
    systemctl --user daemon-reload
    systemctl --user enable --now ivc.service
    have loginctl && loginctl enable-linger "$(id -un)" >/dev/null 2>&1 || true
  else
    # No systemd user session (containers, WSL1, minimal servers): start now,
    # and add a desktop autostart entry where a desktop exists.
    mkdir -p "$(dirname "$XDG_AUTOSTART")"
    cat > "$XDG_AUTOSTART" <<DESK
[Desktop Entry]
Type=Application
Name=IshervonsAI VC
Exec=env IVC_ROOT="$ROOT" ${NPM_PREFIX_OVERRIDE:+NPM_CONFIG_PREFIX="$NPM_PREFIX_OVERRIDE"} "$ENGINE" $SERVE_ARGS
X-GNOME-Autostart-enabled=true
DESK
    # shellcheck disable=SC2086  # SERVE_ARGS is a fixed word list built above
    IVC_ROOT="$ROOT" nohup "$ENGINE" $SERVE_ARGS >> "$ROOT/PlatformEngine/Logs/server.log" 2>&1 &
  fi

  info "Waiting for the platform to answer on port $PORT (the first start can take up to 5 minutes)"
  up=0
  for _ in $(seq 1 300); do
    if curl --noproxy '*' -fsS "http://127.0.0.1:$PORT/api/health" >/dev/null 2>&1; then up=1; break; fi
    sleep 1
  done
  [ "$up" = 1 ] || die "The platform did not answer within 5 minutes. Run 'ivc doctor': it finds the problem and fixes it. The server log is $ROOT/PlatformEngine/Logs/server.log"
  URL="http://127.0.0.1:$PORT"
  if [ "$OS" = darwin ]; then open "$URL" >/dev/null 2>&1 || true
  elif have xdg-open && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then xdg-open "$URL" >/dev/null 2>&1 || true
  fi
fi

say "Installed"
if [ -f "$ROOT/kit/install.sh" ]; then UNINSTALL="bash \"$ROOT/kit/install.sh\" --uninstall"; else UNINSTALL="run the install command again, then use the uninstaller in $ROOT/kit"; fi
cat <<DONE
    Open:            http://127.0.0.1:$PORT              (Builder - type or say what you need)
                     http://127.0.0.1:$PORT/controlroom  (Control Room - progress and checks)
    Next step:       get free keys (list below), then paste them all into Gini or the Builder box
    Check it works:  $BIN/ivc check     (plain-English report)
    Something wrong: $BIN/ivc doctor    (finds and fixes problems by itself)
    Manuals:         $ROOT/kit/docs        (Installation, User and Test manuals)
    Uninstall:       $UNINSTALL
DONE
"$BIN/ivc" free-keys 2>/dev/null || true
if [ "${IVC_TEAM:-0}" = 1 ]; then
  info "Team mode: FIRST open the address above, click \"First time here? Create your organisation\", then use \"Team & sharing\" to add people."
fi
