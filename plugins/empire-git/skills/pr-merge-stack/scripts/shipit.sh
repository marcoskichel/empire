#!/usr/bin/env bash
# shipit.sh — Wait for every CI check on a PR, then merge it bypassing review rules.
# Part of the empire-git plugin (Claude Code and OpenAI Codex).
#
# Usage:
#   shipit.sh [PR] [squash|merge|rebase]   # default: current branch's PR, squash
#
# Waits for all checks (not only required ones: an aggregate gate job may not
# exist yet while its dependencies run), aborts on any failure, then merges via
# the async merge API with bypass_rules. That API is the only one GitHub accepts
# for stacked PRs, and direct_merge skips any merge queue. Polls the merge request
# and exits 0 once merged, or prints GitHub's reason when it fails.

set -euo pipefail

die() {
  printf '\033[1;31mERROR:\033[0m %s\n' "$1" >&2
  exit 1
}

info() {
  printf '\033[1;34m==>\033[0m %s\n' "$1"
}

command -v gh >/dev/null 2>&1 || die "gh CLI not installed (https://cli.github.com/)"

PR="${1:-$(gh pr view --json number --jq .number)}"
METHOD="${2:-squash}"
[[ "$PR" =~ ^[0-9]+$ ]] || die "PR must be a number (got '$PR')"
[[ "$METHOD" =~ ^(squash|merge|rebase)$ ]] || die "method must be squash, merge or rebase (got '$METHOD')"

info "Waiting for checks on #$PR to register"
for _ in $(seq 24); do
  out="$(gh pr checks "$PR" 2>&1)" && break
  [[ "$out" == *"no checks reported"* ]] || break
  sleep 5
done

info "Waiting for CI on #$PR"
gh pr checks "$PR" --watch --fail-fast --interval 15 >/dev/null || die "CI failed on #$PR — not merging"

SHA="$(gh pr view "$PR" --json headRefOid --jq .headRefOid)"
info "CI green; merging #$PR ($METHOD) at $SHA"
FIELDS='[.status, (.details.uuid // ""), (.details.message // "")] | join("|")'
RESULT="$(gh api -X PUT "repos/{owner}/{repo}/pulls/$PR/merge-async" \
  -f merge_method="$METHOD" \
  -f merge_action=direct_merge \
  -f sha="$SHA" \
  -F bypass_rules=true \
  --jq "$FIELDS")" || die "GitHub refused to merge #$PR (error above)"
IFS='|' read -r STATUS UUID MESSAGE <<<"$RESULT"

for _ in $(seq 60); do
  [[ "$STATUS" == "pending" ]] || break
  sleep 5
  RESULT="$(gh api "repos/{owner}/{repo}/pulls/$PR/merge-async/$UUID" --jq "$FIELDS")"
  IFS='|' read -r STATUS _ MESSAGE <<<"$RESULT"
done

case "$STATUS" in
  merged) info "#$PR merged" ;;
  enqueued) info "#$PR added to the merge queue: $MESSAGE" ;;
  failed) die "merge of #$PR failed: $MESSAGE" ;;
  pending) die "#$PR still merging after 5 minutes — check the PR page" ;;
  *) die "unexpected merge status '$STATUS' for #$PR: $MESSAGE" ;;
esac
