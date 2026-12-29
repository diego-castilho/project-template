#!/usr/bin/env bash
# ============================================================================
# Turns the standard's git hooks on in this clone (CONTRIBUTING, "Commits").
# ============================================================================
# Git does not copy hooks with a clone, so each clone needs this once:
# install.sh and the SessionStart hook run it, and so can you. It only points
# core.hooksPath at .standards/hooks. If the clone already uses other hooks
# (husky, pre-commit, Git LFS, a global hooksPath), it changes nothing and
# says so: those hooks can call .standards/hooks/commit-msg and pre-push.
# Usage: .standards/git-hooks.sh   (exit 1 when other hooks are in the way)
# ============================================================================
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
want=".standards/hooks"
current="$(git config core.hooksPath || true)"
[ "$current" = "$want" ] && exit 0
if [ -n "$current" ]; then
  echo "hooks do git não ligados: core.hooksPath já é '$current'. Chame $want/commit-msg e $want/pre-push a partir deles."
  exit 1
fi
others="$(find "$(git rev-parse --git-common-dir)/hooks" -type f ! -name '*.sample' 2>/dev/null | sed 's#.*/##' | tr '\n' ' ')"
if [ -n "$others" ]; then
  echo "hooks do git não ligados: este clone já tem ${others}em .git/hooks. Chame $want/commit-msg e $want/pre-push a partir deles."
  exit 1
fi
git config --local core.hooksPath "$want"
echo "hooks do git ligados: core.hooksPath = $want (commit-msg e pre-push)"
