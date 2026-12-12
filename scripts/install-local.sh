#!/usr/bin/env bash
# Shared fresh-install implementation for source builds and Linux packages.
# No privilege changes: the matching helper must already be administrator-provisioned.
set -euo pipefail
umask 077
[[ $# -ge 1 && $# -le 2 ]] || { printf 'Usage: %s TRUSTED_SANDBOX [RUNTIME_SOURCE]\n' "$0" >&2; exit 2; }
ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
VERSION=$(tr -d '[:space:]' < "$ROOT/VERSION")
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z][0-9A-Za-z.-]*)?$ ]] || { printf 'PACKAGED_INSTALL_VERSION_REFUSED\n' >&2; exit 21; }
BUILD="$ROOT/build/bin"
if [[ $# -eq 2 ]]; then BUILD=$2; fi
BUILD=$(realpath -e -- "$BUILD")
APPROOT="$HOME/.local/share/chatgpt-cef-v2"
RUNTIME="$APPROOT/runtime-v$VERSION"
LAUNCHER="$HOME/.local/bin/chatgpt-cef-v2"
DESKTOP="$HOME/.local/share/applications/chatgpt-cef-v2.desktop"
[[ -f "$BUILD/chatgpt-cef-v2" && ! -L "$BUILD/chatgpt-cef-v2" && -x "$BUILD/chatgpt-cef-v2" && -f "$BUILD/chrome-sandbox" && ! -L "$BUILD/chrome-sandbox" ]] || { printf 'PACKAGED_INSTALL_PAYLOAD_MISSING\n' >&2; exit 20; }
[[ ! -e "$RUNTIME" && ! -L "$RUNTIME" ]] || { printf 'PACKAGED_INSTALL_TARGET_EXISTS\n' >&2; exit 20; }
[[ "$(realpath -e -- "$HOME")" == "$HOME" ]] || { printf 'PACKAGED_INSTALL_HOME_REFUSED\n' >&2; exit 21; }
for parent in "$HOME/.local" "$HOME/.local/share" "$APPROOT" "$HOME/.local/bin" "$HOME/.local/share/applications"; do
  [[ ! -L "$parent" ]] || { printf 'PACKAGED_INSTALL_ANCESTOR_REFUSED\n' >&2; exit 21; }
done
for existing in "$LAUNCHER" "$DESKTOP"; do
  [[ ! -e "$existing" && ! -L "$existing" ]] || { printf 'PACKAGED_INSTALL_EXISTING_LAUNCHER_REFUSED: use the manual transactional installer\n' >&2; exit 22; }
done
# This guard is deliberately executed before creating any installation paths.
# Use the canonical external helper, not a mutable user-writable payload path.
helper=$(realpath -e -- "$1") || { printf 'PACKAGED_INSTALL_SANDBOX_UNTRUSTED\n' >&2; exit 25; }
[[ -f "$helper" && ! -L "$helper" ]] || { printf 'PACKAGED_INSTALL_SANDBOX_UNTRUSTED\n' >&2; exit 25; }
read -r uid gid mode < <(stat -Lc '%u %g %a' -- "$helper")
[[ "$uid" == 0 && "$gid" == 0 && "$mode" == 4755 ]] || { printf 'PACKAGED_INSTALL_SANDBOX_UNTRUSTED\n' >&2; exit 25; }
parent=$(dirname -- "$helper")
while :; do
  read -r uid mode < <(stat -Lc '%u %a' -- "$parent")
  if [[ "$uid" != 0 || ! "$mode" =~ ^[0-7]{3,4}$ ]] || (( (8#$mode & 8#022) != 0 )); then
    printf 'PACKAGED_INSTALL_SANDBOX_ANCESTOR_UNTRUSTED\n' >&2; exit 25
  fi
  [[ "$parent" == / ]] && break
  parent=$(dirname -- "$parent")
done
SAN_SHA=$(sha256sum -- "$BUILD/chrome-sandbox" | awk '{print $1}')
[[ "$(sha256sum -- "$helper" | awk '{print $1}')" == "$SAN_SHA" ]] || { printf 'PACKAGED_INSTALL_SANDBOX_HASH_MISMATCH\n' >&2; exit 25; }
mkdir -p "$APPROOT" "$HOME/.local/bin" "$HOME/.local/share/applications"
# An exclusive mkdir prevents replacing an existing version. Leave a failed
# partial copy for explicit inspection, never recursively delete unknown data.
mkdir -- "$RUNTIME"
shopt -s dotglob nullglob
for part in "$BUILD"/*; do
  [[ "$(basename -- "$part")" == chrome-sandbox ]] && continue
  cp -a -- "$part" "$RUNTIME/"
done
ln -s -- "$helper" "$RUNTIME/chrome-sandbox"
BIN_SHA=$(sha256sum -- "$RUNTIME/chatgpt-cef-v2" | awk '{print $1}')
# Do not overwrite any launcher or desktop entry that appeared after preflight.
set -o noclobber
{
  printf '%s\n' '#!/usr/bin/env bash' 'set -euo pipefail' 'umask 077'
  printf 'RUNTIME="$HOME/.local/share/chatgpt-cef-v2/runtime-v%s"\n' "$VERSION"
  printf 'EXPECTED_BIN_SHA=%q\nEXPECTED_SANDBOX_SHA=%q\nEXPECTED_HELPER=%q\n' "$BIN_SHA" "$SAN_SHA" "$helper"
  cat <<'LAUNCH'
BIN="$RUNTIME/chatgpt-cef-v2"
SANDBOX="$RUNTIME/chrome-sandbox"
fail(){ printf 'ChatGPT CEF V2: %s\n' "$1" >&2; exit "$2"; }
[[ -f "$BIN" && ! -L "$BIN" && -x "$BIN" ]] || fail "executable missing" 20
[[ -L "$SANDBOX" && -f "$SANDBOX" ]] || fail "sandbox missing" 21
[[ "$(realpath -e -- "$SANDBOX")" == "$EXPECTED_HELPER" ]] || fail "sandbox target mismatch" 22
read -r uid gid mode < <(stat -Lc '%u %g %a' -- "$SANDBOX")
[[ "$mode" == 4755 && "$uid" == 0 && "$gid" == 0 ]] || fail "unsafe sandbox permissions" 22
[[ "$(sha256sum -- "$BIN" | awk '{print $1}')" == "$EXPECTED_BIN_SHA" ]] || fail "binary SHA256 mismatch" 23
[[ "$(sha256sum -- "$SANDBOX" | awk '{print $1}')" == "$EXPECTED_SANDBOX_SHA" ]] || fail "sandbox SHA256 mismatch" 24
cd "$RUNTIME"
exec "$BIN" "$@"
LAUNCH
} > "$LAUNCHER"
chmod 0755 "$LAUNCHER"
cat > "$DESKTOP" <<DESKTOP
[Desktop Entry]
Version=1.0
Type=Application
Name=Remote Commander Browser
Comment=Remote Commander Browser native CEF shell
Exec=$LAUNCHER
TryExec=$LAUNCHER
Icon=remote-commander-browser
Terminal=false
Categories=Network;Utility;
StartupWMClass=ChatGPT-CEF-V2
StartupNotify=false
DESKTOP
chmod 0644 "$DESKTOP"
printf 'INSTALL=PASS\nRUNTIME=%s\nLAUNCHER=%s\nBINARY_SHA256=%s\n' "$RUNTIME" "$LAUNCHER" "$BIN_SHA"
printf 'Profile data is preserved. The administrator-provisioned sandbox is not modified.\n'
