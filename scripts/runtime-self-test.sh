#!/usr/bin/env bash
set -euo pipefail
umask 077

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BIN="$ROOT/build/bin/chatgpt-cef-v2"
SANDBOX="$ROOT/build/bin/chrome-sandbox"
QA="$ROOT/.qa"
PROFILE=$(mktemp -d /tmp/chatgpt-cef-v2-selftest.XXXXXX)
trap 'rm -rf "$PROFILE"' EXIT
mkdir -p "$QA"

[[ -n "${DISPLAY:-}" ]] || { printf 'DISPLAY is not set; runtime self-test requires X11.\n' >&2; exit 20; }
[[ -x "$BIN" ]] || { printf 'Build first: ./scripts/build-release.sh\n' >&2; exit 21; }
[[ -e "$SANDBOX" ]] || { printf 'chrome-sandbox is missing.\n' >&2; exit 22; }
read -r mode owner group < <(stat -Lc '%a %U %G' "$SANDBOX")
if [[ "$mode" != '4755' || "$owner" != 'root' || "$group" != 'root' ]]; then
  printf 'Sandbox must be root:root mode 4755 before runtime testing.\n' >&2
  printf 'sudo chown root:root %q && sudo chmod 4755 %q\n' "$SANDBOX" "$SANDBOX" >&2
  exit 23
fi

set +e
timeout 18 "$BIN" \
  --cgwa-profile-dir="$PROFILE" \
  --background-test --self-test --shutdown-self-test \
  >"$QA/runtime-selftest.out" 2>&1
rc=$?
set -e

[[ "$rc" -eq 0 ]] || { printf 'RUNTIME_SELFTEST=FAIL rc=%s\n' "$rc" >&2; exit 24; }
# R105_OUTPUT_FATAL_BEGIN
# A zero parent exit does not prove the CEF child process was healthy.
# Suppress raw diagnostic output, which may contain private session data.
if [[ ! -f "$QA/runtime-selftest.out" || ! -r "$QA/runtime-selftest.out" ]]; then
  printf 'RUNTIME_SELFTEST=FAIL captured output unavailable.\n' >&2
  exit 31
fi
fatal_scan_rc=0
grep -Eiq 'FATAL|SIGABRT|SIGSEGV|segfault|segmentation fault|aborted|stack smashing detected|stack buffer overflow|AddressSanitizer|ThreadSanitizer|GPU process isn.t usable' "$QA/runtime-selftest.out" || fatal_scan_rc=$?
case "$fatal_scan_rc" in
  0) printf 'RUNTIME_SELFTEST=FAIL fatal child diagnostic in captured output; inspect private QA log.\n' >&2; exit 30 ;;
  1) ;;
  *) printf 'RUNTIME_SELFTEST=FAIL captured output scan error.\n' >&2; exit 31 ;;
esac
# R105_OUTPUT_FATAL_END
# Read only from this run's private, uniquely created profile. A stale
# .qa/chrome_debug.log may be retained for diagnostics, never for admission.
LOG="$PROFILE/chrome_debug.log"
[[ -f "$LOG" && -r "$LOG" && ! -L "$LOG" ]] || { printf 'CEF debug log not produced.\n' >&2; exit 25; }
cp -f -- "$LOG" "$QA/chrome_debug.log" || { printf 'CEF debug log snapshot failed.\n' >&2; exit 31; }
grep -q 'CGWA_SELFTEST PASS' "$LOG" || { printf 'Tab lifecycle PASS marker missing.\n' >&2; exit 26; }
grep -q 'CGWA_SHUTDOWN FINALIZE' "$LOG" || { printf 'Shutdown finalize marker missing.\n' >&2; exit 27; }
grep -q 'CGWA_SHUTDOWN WINDOW_DESTROYED' "$LOG" || { printf 'Window-destroyed marker missing.\n' >&2; exit 28; }
# Keep private diagnostics inside QA logs; never echo raw content.
# Unlike a boolean grep gate, an I/O/regex failure must not be a clean PASS.
log_fatal_scan_rc=0
grep -Eq 'FATAL|GPU process isn.t usable|segfault|stack smashing|trap' "$LOG" || log_fatal_scan_rc=$?
case "$log_fatal_scan_rc" in
  0) printf 'RUNTIME_SELFTEST=FAIL fatal CEF log diagnostic; inspect private QA log.\n' >&2; exit 29 ;;
  1) ;;
  *) printf 'RUNTIME_SELFTEST=FAIL CEF log scan error.\n' >&2; exit 31 ;;
esac

printf 'RUNTIME_SELFTEST=PASS\n'
