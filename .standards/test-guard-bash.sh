#!/usr/bin/env bash
# ============================================================================
# Tests for .claude/hooks/guard-bash.sh — run: bash .standards/test-guard-bash.sh
# ============================================================================
# Each case feeds a command to the hook and checks the decision: allow (no
# output), ask or deny. A test config stands in for .standards.json, and a
# stub gh on PATH stands in for GitHub: it answers with the PR given to the
# case, or fails as for a PR that does not exist. The result never depends on
# the pull requests of the repository the tests run in (#19).
# ============================================================================
set -u
here="$(cd "$(dirname "$0")" && pwd)"
guard="$here/../.claude/hooks/guard-bash.sh"
fail=0; n=0

tmp="$(mktemp -d)"
trap 'command rm -rf "$tmp"' EXIT
cat > "$tmp/standards.json" <<'EOF'
{
  "production": { "paths": ["~/Docker"], "containers": ["app-backend", "postgres"] },
  "xrepo": { "enabled": true, "self": "app", "repos": ["owner/app-ios"] }
}
EOF

cat > "$tmp/gh" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$FAKE_GH_LOG"
[ -n "$FAKE_GH_PR" ] || { echo "no pull requests found" >&2; exit 1; }
printf '%s\n' "$FAKE_GH_PR"
EOF
chmod +x "$tmp/gh"
run() { jq -cn --arg n "$1" --arg c "$2" --arg at "${3:-2026-01-01T00:00:00Z}" \
  '{name: $n, workflowName: "CI", startedAt: $at} + (if $c == "PENDING" then {status: "QUEUED", conclusion: ""} else {status: "COMPLETED", conclusion: $c} end)'; }
green="$(run verify SUCCESS)"
pr() { # base title [check…]; one green check when none is given, "none" for no checks
  local b="$1" t="$2"; shift 2; [ $# -eq 0 ] && set -- "$green"; [ "$1" = none ] && shift
  printf '%s\n' "$@" | jq -cs --arg b "$b" --arg t "$t" '{baseRefName: $b, title: $t, statusCheckRollup: .}'
}

check() { # $1 expected (allow|ask|deny), $2 command, $3 optional PR the stub gh returns
  n=$((n+1))
  : > "$tmp/gh.log"
  out="$(jq -cn --arg c "$2" '{tool_name:"Bash",tool_input:{command:$c}}' \
    | STANDARDS_CONFIG="$tmp/standards.json" FAKE_GH_PR="${3:-}" FAKE_GH_LOG="$tmp/gh.log" PATH="$tmp:$PATH" bash "$guard")"
  got="$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision // empty' 2>/dev/null)"
  [ -z "$got" ] && got=allow
  if [ "$got" != "$1" ]; then
    fail=$((fail+1)); printf 'FAIL  expected %-5s got %-5s  %.200s\n' "$1" "$got" "$2"
  fi
}
asked_gh() { # $1 text the last case must have passed to gh
  n=$((n+1)); grep -qF -- "$1" "$tmp/gh.log" || { fail=$((fail+1)); printf 'FAIL  gh was not called with: %s\n' "$1"; }
}

# allow — everyday work
check allow 'git status'
check allow 'git push -u origin fix/236-dedup'
check allow 'git push origin develop'
check allow 'git push -u origin feat/main-menu'
check allow 'git log --oneline origin/main -5'
check allow 'git tag --sort=-creatordate | head'
check allow 'git tag -l "v1.*"'
check allow 'gh release list'
check allow 'gh release view v1.2.0'
check allow 'docker logs --since 5m app-backend'
check allow 'docker ps --format "{{.Names}}"'
check allow 'docker exec app-backend-dev node -p 1'
check allow 'docker compose -f docker-compose.dev.yml up -d app-backend-dev'
check allow 'command rm -f /tmp/claude-1000/scratchpad/a.md'
check allow 'rm -rf /private/tmp/wt'
check allow 'gh issue list -R owner/app-ios --label xrepo'
check allow 'gh issue create -R owner/app --title x --body-file /tmp/b.md'
check allow 'gh pr merge 1 --merge --delete-branch' "$(pr develop 'feat(x): something')"
check allow 'grep -n main CONTRIBUTING.md'
check allow 'echo "remain in place"'
check allow 'ls -la ~/Docker/*.archive'
check allow "grep -E '^KEY_' ~/Docker/.env 2>/dev/null | cut -d= -f1"
check allow 'git worktree list'
check allow 'git push --force-with-lease origin feat/x'

# deny — never
check deny 'git push origin main'
check deny 'git push origin HEAD:main'
check deny 'git push --force origin +main'
check deny 'cd x && git push origin main && echo ok'
check deny 'git push --force origin develop'
check deny 'gh pr merge 2 --merge' "$(pr main 'chore(deps): bump foo')"

# deny — merge without green checks
check allow 'gh pr merge 5 --merge' "$(pr develop 'feat(x): y' "$green" "$(run e2e SKIPPED)")"
check deny 'gh pr merge 5 --merge' "$(pr develop 'feat(x): y' "$green" "$(run e2e FAILURE)")"
check deny 'gh pr merge 5 --merge' "$(pr develop 'feat(x): y' "$(run verify CANCELLED)")"
check deny 'gh pr merge 5 --merge' "$(pr develop 'feat(x): y' "$(run verify PENDING)")"
check allow 'gh pr merge 5 --merge --auto' "$(pr develop 'feat(x): y' "$(run verify PENDING)")"
check allow 'gh pr merge 5 --merge' "$(pr develop 'feat(x): y' "$(run verify CANCELLED)" "$(run verify SUCCESS 2026-01-02T00:00:00Z)")"
check deny 'gh pr merge 5 --merge' "$(pr develop 'feat(x): y' "$green" "$(run verify PENDING 0001-01-01T00:00:00Z)")"
check deny 'gh pr merge 5 --merge' "$(pr develop 'feat(x): y' '{"context": "snyk", "state": "FAILURE"}')"
check ask 'gh pr merge 5 --merge' "$(pr develop 'feat(x): y' none)"
check deny 'gh pr merge 3 --squash --subject "release: v1.4.0"' "$(pr main 'release: v1.4.0' "$(run verify FAILURE)")"
check deny 'gh pr merge 5 --merge --admin' "$(pr develop 'feat(x): y')"

# deny — skipping the git hooks
check deny 'git commit --no-verify -m "docs: x"'
check deny 'git commit -nm "docs: x"'
check deny 'git commit -m "docs: x" -n'
check deny 'git push --no-verify origin feat/x'
check deny 'git -C /tmp/wt commit --amend --no-edit --no-verify'
check deny 'git -c core.hooksPath=/dev/null commit -m "docs: x"'
check allow 'git commit -m "docs: never use --no-verify or -n"'
check allow "git commit -am 'docs: x'"
check allow 'git commit --amend --no-edit -S'
check allow 'git commit --no-gpg-sign -m "docs: x"'       # local only: pre-push refuses it
check allow 'git log -n 5 && git commit -m "docs: x"'
check allow 'git push -n origin feat/x'                    # dry run

# deny — merge and commit through the API
check deny 'gh api -X PUT repos/o/r/pulls/5/merge -f merge_method=merge'
check deny 'gh api --method=PUT repos/o/r/contents/a.md -f message=x'
check deny 'gh api repos/o/r/git/refs -f ref=refs/heads/x -f sha=abc'
check deny "gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"x\"}) { clientMutationId } }'"
check deny "gh api graphql -f query='mutation {
  createCommitOnBranch(input: {}) { clientMutationId } }'"
check allow 'gh api repos/o/r/contents/a.md'
check allow 'gh api repos/o/r/pulls/5/merge'
check allow 'gh api repos/o/r/git/refs --jq ".[].ref"'
check allow 'gh api repos/o/r/rulesets'

# a match early in a command longer than a pipe buffer is still a match
check deny "git push origin main
$(yes 'echo padding' | head -8000)"

# ask — the maintainer confirms
check ask 'gh pr merge 3 --squash --subject "release: v1.4.0"' "$(pr main 'release: v1.4.0')"
check ask 'gh pr merge 4 --squash --subject "hotfix: v1.4.1"' "$(pr main 'hotfix: v1.4.1')"
check ask 'gh pr merge 99 --merge'                        # no such PR: the base cannot be checked (#19)
asked_gh 'pr view 99'
check allow 'gh pr merge 99 --merge' "$(pr develop 'feat(x): something')"   # same number, PR into develop (#19)
check deny 'gh pr merge 99 -R owner/app --merge' "$(pr main 'feat(x): something')"
asked_gh 'pr view 99 -R owner/app'
check ask 'gh api -X PUT repos/o/r/rulesets/1 --input r.json'
check ask 'git config core.hooksPath .husky'
check ask 'git config --local commit.gpgsign false'
check ask 'git config --unset core.hooksPath'
check allow 'git config --get core.hooksPath'
check allow 'git config core.hooksPath'
check ask 'git tag -s v1.4.0 -m v1.4.0 origin/main'
check ask 'git tag -d v1.4.0'
check ask 'git push origin v1.4.0'
check ask 'git push --tags'
check ask 'gh release create v1.4.0 --verify-tag --latest'
check ask 'gh release edit v1.3.0 --notes-file n.md'
check ask 'cd ~/Docker && docker compose up -d --build app-backend'
check ask 'docker compose -f /Users/someone/Docker/docker-compose.yml restart postgres'
check ask 'docker restart app-backend'
check ask 'docker exec postgres psql -c "select 1"'
check ask 'command cp a.yml ~/Docker/docker-compose.yml'
check ask 'echo x > ~/Docker/.env'
check ask 'rm -f README.md'
check ask 'git push origin --delete fix/old'
check ask 'git branch -D fix/old'
check ask 'psql -c "DROP TABLE trades"'
check ask 'gh issue create -R owner/app-ios --title x --body-file /tmp/b.md'
check ask 'gh issue comment 12 -R owner/app-ios --body ok'

echo "guard-bash: $((n-fail))/$n ok"
[ "$fail" -eq 0 ]
