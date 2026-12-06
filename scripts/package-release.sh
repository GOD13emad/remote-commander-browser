#!/usr/bin/env bash
set -euo pipefail
umask 022

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
VERSION=$(tr -d '[:space:]' < "$ROOT/VERSION")
BUILD="$ROOT/build/bin"
CEF="$ROOT/.deps/cef"
DIST="$ROOT/dist"
NAME="remote-commander-browser-v${VERSION}-linux-x86_64"
STAGE="$DIST/$NAME"
ARCHIVE="$DIST/$NAME.tar.gz"

[[ -x "$BUILD/chatgpt-cef-v2" ]] || { printf 'Build first.\n' >&2; exit 20; }
[[ -f "$CEF/LICENSE.txt" && -f "$CEF/CREDITS.html" ]] || { printf 'Pinned CEF license/credits missing.\n' >&2; exit 21; }

rm -rf "$STAGE"
mkdir -p "$STAGE/runtime" "$STAGE/third_party"
cp -a "$BUILD/." "$STAGE/runtime/"
cp "$CEF/LICENSE.txt" "$STAGE/third_party/CEF_LICENSE.txt"
cp "$CEF/CREDITS.html" "$STAGE/third_party/CEF_CREDITS.html"
cp "$ROOT/NOTICE.md" "$ROOT/THIRD_PARTY_NOTICES.md" "$ROOT/RELEASE_NOTES.md" "$STAGE/"

cat > "$STAGE/install.sh" <<INSTALL
#!/usr/bin/env bash
set -euo pipefail
umask 077
HERE=\$(cd "\$(dirname "\${BASH_SOURCE[0]}")" && pwd)
TARGET="\$HOME/.local/share/chatgpt-cef-v2/runtime-v${VERSION}"
LAUNCHER="\$HOME/.local/bin/chatgpt-cef-v2"
DESKTOP="\$HOME/.local/share/applications/chatgpt-cef-v2.desktop"
[[ ! -e "\$TARGET" && ! -L "\$TARGET" ]] || { echo "Target exists: \$TARGET" >&2; exit 20; }
[[ "\$(realpath -e -- "\$HOME")" == "\$HOME" ]] || { printf 'PACKAGED_INSTALL_HOME_REFUSED\\n' >&2; exit 21; }
for parent in "\$HOME/.local" "\$HOME/.local/share" "\$HOME/.local/share/chatgpt-cef-v2" "\$HOME/.local/bin" "\$HOME/.local/share/applications"; do
  [[ ! -L "\$parent" ]] || { printf 'PACKAGED_INSTALL_ANCESTOR_REFUSED\\n' >&2; exit 21; }
done
for existing in "\$LAUNCHER" "\$DESKTOP"; do
  [[ ! -e "\$existing" && ! -L "\$existing" ]] || { printf 'PACKAGED_INSTALL_EXISTING_LAUNCHER_REFUSED: use the manual transactional installer\\n' >&2; exit 22; }
done
mkdir -p "\$(dirname "\$TARGET")" "\$HOME/.local/bin" "\$HOME/.local/share/applications"
cp -a "\$HERE/runtime" "\$TARGET"
sudo chown root:root "\$TARGET/chrome-sandbox"
sudo chmod 4755 "\$TARGET/chrome-sandbox"
BIN_SHA=\$(sha256sum "\$TARGET/chatgpt-cef-v2" | awk '{print \$1}')
SAN_SHA=\$(sha256sum "\$TARGET/chrome-sandbox" | awk '{print \$1}')
{
  printf '%s\n' '#!/usr/bin/env bash' 'set -euo pipefail' 'umask 077'
  printf 'RUNTIME=%q\nEXPECTED_BIN_SHA=%q\nEXPECTED_SANDBOX_SHA=%q\n' "\$TARGET" "\$BIN_SHA" "\$SAN_SHA"
  cat <<'LAUNCH'
BIN="\$RUNTIME/chatgpt-cef-v2"
SANDBOX="\$RUNTIME/chrome-sandbox"
fail(){ printf 'ChatGPT CEF V2: %s\\n' "\$1" >&2; exit "\$2"; }
[[ -x "\$BIN" ]] || fail "executable missing" 20
[[ -f "\$SANDBOX" ]] || fail "sandbox missing" 21
read -r mode owner group < <(stat -Lc '%a %U %G' "\$SANDBOX")
[[ "\$mode" == 4755 && "\$owner" == root && "\$group" == root ]] || fail "unsafe sandbox permissions" 22
[[ "\$(sha256sum "\$BIN" | awk '{print \$1}')" == "\$EXPECTED_BIN_SHA" ]] || fail "binary SHA256 mismatch" 23
[[ "\$(sha256sum "\$SANDBOX" | awk '{print \$1}')" == "\$EXPECTED_SANDBOX_SHA" ]] || fail "sandbox SHA256 mismatch" 24
cd "\$RUNTIME"
exec "\$BIN" "\$@"
LAUNCH
} > "\$LAUNCHER"
chmod 0755 "\$LAUNCHER"
cat > "\$DESKTOP" <<DESKTOP
[Desktop Entry]
Version=1.0
Type=Application
Name=Remote Commander Browser
Comment=Remote Commander Browser native CEF shell
Exec=\$LAUNCHER
TryExec=\$LAUNCHER
Icon=applications-internet
Terminal=false
Categories=Network;Utility;
StartupWMClass=ChatGPT-CEF-V2
StartupNotify=false
DESKTOP
chmod 0644 "\$DESKTOP"
echo "INSTALL=PASS"
echo "RUNTIME=\$TARGET"
echo "BINARY_SHA256=\$BIN_SHA"
INSTALL

# Package the same guarded uninstaller tested from the source tree.
# No duplicate deletion implementation or implicit profile purge.
mkdir -p "$STAGE/scripts"
cp "$ROOT/VERSION" "$STAGE/VERSION"
install -m 0755 "$ROOT/scripts/uninstall-local.sh" "$STAGE/scripts/uninstall-local.sh"
install -m 0755 "$ROOT/scripts/linux_transactional_install.py" "$STAGE/scripts/linux_transactional_install.py"
cat > "$STAGE/install-transactional.sh" <<'TRANSACTIONAL'
#!/usr/bin/env bash
set -euo pipefail
umask 077
HERE=$(cd -- "$(dirname -- "$0")" && pwd -P)
[[ $# -eq 2 ]] || { printf 'Usage: %s INSTALL_ROOT TRUSTED_SANDBOX\n' "$0" >&2; exit 2; }
VERSION=$(tr -d '[:space:]' < "$HERE/VERSION")
exec python3 "$HERE/scripts/linux_transactional_install.py" \
  --source="$HERE/runtime" --install-root="$1" --trusted-sandbox="$2" --version="$VERSION"
TRANSACTIONAL
chmod 0755 "$STAGE/install-transactional.sh"
cat > "$STAGE/uninstall.sh" <<'UNINSTALL'
#!/usr/bin/env bash
set -euo pipefail
HERE=$(cd -- "$(dirname -- "$0")" && pwd -P)
[[ $# -eq 0 ]] || { printf 'PACKAGED_UNINSTALL_ARGUMENT_REFUSED\n' >&2; exit 2; }
exec bash "$HERE/scripts/uninstall-local.sh"
UNINSTALL
chmod 0755 "$STAGE/install.sh" "$STAGE/uninstall.sh"

cat > "$STAGE/README.txt" <<'TXT'
Unofficial third-party ChatGPT CEF client for Linux.
For a fresh install only, ./install.sh refuses an existing shared launcher or desktop entry.
It requires administrator approval for Chromium's SUID sandbox.
For a side-by-side installation, use Python 3 and:
  ./install-transactional.sh INSTALL_ROOT TRUSTED_SANDBOX
Supply a separately administrator-provisioned trusted sandbox matching the packaged helper.
The transactional path never invokes sudo, never changes the default desktop launcher or
profile, and retains the previous version for rollback. Launch from INSTALL_ROOT/current/launch.sh
only after successful validation and owner acceptance. It is not an automatic updater.
Run ./uninstall.sh to retire the fresh-install runtime of this version; it refuses unsafe paths and shared sandbox dependencies. Transactional version directories are not removed by this command.
The ChatGPT browser profile is stored separately under ~/.config/chatgpt-cef-v2 and is preserved by packaged uninstall.
See NOTICE.md and THIRD_PARTY_NOTICES.md.
TXT

(
  cd "$STAGE"
  find . -type f ! -name SHA256SUMS.txt -print0 | sort -z | xargs -0 sha256sum
) > "$STAGE/SHA256SUMS.txt"
(cd "$STAGE" && sha256sum -c SHA256SUMS.txt >/dev/null)

rm -f "$ARCHIVE" "$ARCHIVE.sha256"
tar -C "$DIST" -czf "$ARCHIVE" "$NAME"
(cd "$DIST" && sha256sum "$NAME.tar.gz" > "$NAME.tar.gz.sha256")
printf 'PACKAGE=%s\nSHA256=%s\n' "$ARCHIVE" "$(awk '{print $1}' "$ARCHIVE.sha256")"
