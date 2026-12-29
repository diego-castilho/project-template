#!/usr/bin/env bash
# ============================================================================
# Branch protection on GitHub (CONTRIBUTING, "Fluxo de branches", "Commits").
# Creates or updates two rulesets:
#   main    — changes only via PR, squash
#   develop — changes only via PR, merge commit
# Both: no deletion, no force-push, signed commits, and the checks listed in
# requiredChecks of .standards.json green on a branch up to date with the base.
# A required check that never reports blocks every PR, so the names are first
# compared with the checks of the latest PR into develop; if one is missing,
# the rulesets stay as they are (--force applies anyway). Without requiredChecks, the
# rulesets are applied without the checks rule.
# Also sets develop as the default branch, deletes branches on merge and
# turns off rebase merges. Rulesets on private repositories need GitHub Pro
# (or a paid organization plan); without it the script says so and stops.
# Usage: .standards/rulesets.sh [--force] [owner/repo]
# ============================================================================
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
force=0; [ "${1:-}" = "--force" ] && { force=1; shift; }
repo="${1:-$(jq -r '.project.repo // empty' .standards.json)}"
[ -z "$repo" ] && { echo "Informe owner/repo ou defina project.repo em .standards.json" >&2; exit 2; }

echo "Configuração do repositório $repo:"
gh api -X PATCH "repos/$repo" -F delete_branch_on_merge=true -F allow_merge_commit=true \
  -F allow_squash_merge=true -F allow_rebase_merge=false -F allow_update_branch=true \
  -f merge_commit_title=PR_TITLE -f merge_commit_message=PR_BODY \
  -f squash_merge_commit_title=PR_TITLE -f squash_merge_commit_message=PR_BODY >/dev/null &&
  echo "  merge commit e squash com título e descrição do PR; rebase desligado; branch apagada no merge"
if gh api "repos/$repo/branches/develop" >/dev/null 2>&1; then
  gh api -X PATCH "repos/$repo" -f default_branch=develop >/dev/null && echo "  branch padrão: develop"
else
  echo "  (sem branch develop ainda: branch padrão inalterada)"
fi

# GitHub Actions' app id: a check with the same name from another source does
# not count.
ACTIONS_APP=15368
checks="$(jq -c '.requiredChecks // []' .standards.json)"

ruleset() { # name branch merge-method
  local name="$1" branch="$2" method="$3" body id
  body="$(jq -n --arg name "$name" --arg ref "refs/heads/$branch" --arg method "$method" \
    --argjson checks "$checks" --argjson app "$ACTIONS_APP" '{
    name: $name, target: "branch", enforcement: "active",
    conditions: { ref_name: { include: [$ref], exclude: [] } },
    rules: ([ {type: "deletion"}, {type: "non_fast_forward"}, {type: "required_signatures"},
      { type: "pull_request", parameters: {
          required_approving_review_count: 0, dismiss_stale_reviews_on_push: false,
          require_code_owner_review: false, require_last_push_approval: false,
          required_review_thread_resolution: false, allowed_merge_methods: [$method] } } ]
      + (if ($checks | length) > 0 then [ { type: "required_status_checks", parameters: {
          strict_required_status_checks_policy: true, do_not_enforce_on_create: true,
          required_status_checks: ($checks | map({context: ., integration_id: $app})) } } ] else [] end))
  }')"
  id="$(gh api "repos/$repo/rulesets" --jq ".[] | select(.name == \"$name\") | .id" 2>/dev/null || true)"
  local out
  if [ -n "$id" ]; then
    out="$(printf '%s' "$body" | gh api -X PUT "repos/$repo/rulesets/$id" --input - 2>&1)" || { echo "$out" >&2; return 1; }
  else
    out="$(printf '%s' "$body" | gh api -X POST "repos/$repo/rulesets" --input - 2>&1)" || { echo "$out" >&2; return 1; }
  fi
  echo "  ruleset $name ($branch)"
}

# Rulesets on a private repository need GitHub Pro. Ask once, before touching
# anything: on a 403 the API answers with an error body, not a list.
if ! gh api "repos/$repo/rulesets" >/dev/null 2>&1; then
  echo "Rulesets indisponíveis em $repo: em repositório privado, eles exigem GitHub Pro." >&2
  echo "As travas do agente (.claude/hooks) continuam valendo; as do GitHub, não." >&2
  exit 1
fi

if [ "$checks" = "[]" ]; then
  echo "  atenção: sem requiredChecks no .standards.json: o merge não vai exigir CI verde" >&2
elif [ "$force" -eq 0 ]; then
  sha="$(gh api "repos/$repo/pulls?state=all&base=develop&sort=created&direction=desc&per_page=1" --jq '.[0].head.sha // empty')"
  seen="[]"
  [ -n "$sha" ] && seen="$(gh api "repos/$repo/commits/$sha/check-runs?per_page=100" --jq "[.check_runs[] | select(.app.id == $ACTIONS_APP) | .name]")"
  missing="$(jq -rn --argjson want "$checks" --argjson seen "$seen" '$want - $seen | join(", ")')"
  if [ -n "$missing" ]; then
    echo "Rulesets não aplicados: o PR mais recente para a develop não tem o(s) check(s): $missing." >&2
    echo "Exigir um check que não roda trava todos os PRs. Corrija requiredChecks ou o ci.yml, abra um" >&2
    echo "PR com ele e rode de novo (ou use --force, num repositório ainda sem PRs)." >&2
    exit 1
  fi
fi

if ! ruleset "standards-main" main squash; then
  echo "Não foi possível criar os rulesets. Em repositório privado, eles exigem GitHub Pro." >&2
  echo "As travas do agente (.claude/hooks) continuam valendo; as do GitHub, não." >&2
  exit 1
fi
ruleset "standards-develop" develop merge
