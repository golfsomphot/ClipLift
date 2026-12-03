#!/usr/bin/env bash
set -u
cd "$(dirname "$0")/.." || exit 1
status=0
run() {
  printf '\n[RUN] %s\n' "$*"
  if "$@"; then echo '[PASS]'; else echo '[FAIL]'; status=1; fi
}
flutter_check() {
  if ! command -v flutter >/dev/null 2>&1; then
    echo '[SKIP] Flutter SDK not available'; status=2; return 1
  fi
}
case "${1:-all}" in
  all) if flutter_check; then run flutter analyze; run flutter test; fi ;;
  ui) if flutter_check; then run flutter test test/presentation; fi ;;
  logic) if flutter_check; then run flutter test test/domain test/application; fi ;;
  impact) run git diff --check HEAD; run git diff --stat HEAD; run git status --short ;;
  native-ios)
    if [[ "$(uname -s)" != Darwin ]] || ! command -v xcrun >/dev/null; then
      echo '[SKIP] macOS and Xcode required'; status=2
    else
      work="$(mktemp -d)" || exit 1
      trap 'rm -rf -- "$work"' EXIT
      run env TMPDIR="$work" bash packages/video_enhancer_native/ios/Harness/run_harness.sh "$work"
    fi ;;
  *) echo 'Usage: tester.sh [all|ui|logic|impact|native-ios]'; exit 64 ;;
esac
exit "$status"
