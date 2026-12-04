#!/usr/bin/env bash
# shipit.test.sh — Manual self-test for shipit.sh against a fake gh.
# Usage: bash plugins/empire-git/scripts/shipit.test.sh
# Exits non-zero on any failure.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHIPIT="$SCRIPT_DIR/shipit.sh"

FAKE_BIN="$(mktemp -d)"
trap 'rm -rf "$FAKE_BIN"' EXIT

cat >"$FAKE_BIN/gh" <<'EOF'
#!/usr/bin/env bash
case "$*" in
"pr checks"*) exit 0 ;;
"pr view"*headRefOid*) echo abc123 ;;
"api -X PUT"*) [[ -n "$FAKE_PUT" ]] || exit 1; echo "$FAKE_PUT" ;;
"api "*merge-async/*) echo "$FAKE_POLL" ;;
*) echo "unexpected gh call: $*" >&2; exit 99 ;;
esac
EOF
chmod +x "$FAKE_BIN/gh"
export PATH="$FAKE_BIN:$PATH"

run_case() {
  local label="$1" expected_exit="$2" expected_out="$3" out code=0
  out="$(bash "$SHIPIT" 7 2>&1)" || code=$?
  if [[ "$code" != "$expected_exit" || "$out" != *"$expected_out"* ]]; then
    printf 'FAIL: %s\n  exit: %s (want %s)\n  output:\n%s\n' "$label" "$code" "$expected_exit" "$out" >&2
    exit 1
  fi
  printf 'PASS: %s\n' "$label"
}

FAKE_PUT="merged||Already merged" FAKE_POLL="" run_case "merged right away" 0 "#7 merged"
FAKE_PUT="pending|u-1|Merge request enqueued." FAKE_POLL="merged||" run_case "pending then merged" 0 "#7 merged"
FAKE_PUT="pending|u-1|Merge request enqueued." FAKE_POLL="failed||Review required | 1 approval" \
  run_case "pending then failed keeps the reason" 1 "merge of #7 failed: Review required | 1 approval"
FAKE_PUT="" FAKE_POLL="" run_case "request refused" 1 "GitHub refused to merge #7"
FAKE_PUT="enqueued||Added to queue" FAKE_POLL="" run_case "enqueued" 0 "added to the merge queue"
