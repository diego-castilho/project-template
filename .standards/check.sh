#!/usr/bin/env bash
# ============================================================================
# dev-standards checks — the "Auto" rules of CONTRIBUTING.md
# ============================================================================
# Usage:
#   check.sh config                         .standards.json is valid
#   check.sh branch  <head> <base>          branch name and base (Fluxo de branches)
#   check.sh title   <title> <head> <base>  PR title (Pull requests)
#   check.sh subject <subject>              one commit subject (Commits)
#   check.sh commits <base-sha> <head-sha>  commit subjects in the range (Commits)
#   check.sh authorship <base-sha> <head-sha>  no agent as author or co-author (Commits)
#   check.sh body    < <text>               no agent attribution in a PR body (Commits)
#   check.sh message <file>                 message being committed (commit-msg hook)
#   check.sh push    <remote> < <refs>      what is about to be pushed (pre-push hook)
#   check.sh bilingual                      EN/PT pairs have the same sections (Idiomas)
#   check.sh docs                           no private network address in Markdown
#   check.sh dependabot                     every update block waits 7+ days (cooldown)
#   check.sh all-local                      config + bilingual + docs + dependabot (what verify runs)
#
# Exit status 1 on any violation; each one is printed as "✗ <rule>: <detail>",
# and warnings that do not fail as "⚠ <rule>: <detail>".
# Runs on Linux and macOS with bash, git, jq, grep and sed only.
# ============================================================================
set -uo pipefail
cd "$(git rev-parse --show-toplevel 2>/dev/null || pwd)" || exit 2

config="${STANDARDS_CONFIG:-.standards.json}"
errors=0
err()  { printf '✗ %s\n' "$*" >&2; errors=$((errors+1)); }
warn() { printf '⚠ %s\n' "$*" >&2; }
ok()   { printf '✓ %s\n' "$*"; }

TYPES='feat|fix|perf|refactor|style|docs|test|build|ci|chore|revert'
SCOPED_TYPES='feat|fix|perf|refactor'
BRANCH_PREFIXES='feat|fix|docs|refactor|perf|test|chore|ci|build'
SEMVER='[0-9]+\.[0-9]+\.[0-9]+'
# Coding agents, by the e-mail GitHub turns into a contributor. The address and
# not the name: a person may be called Claude. Dependabot and other bots pass.
AGENT_EMAIL='<(noreply@anthropic\.com|(noreply|codex)@openai\.com|cursoragent@cursor\.com|([0-9]+\+)?((copilot|claude)(\[bot\])?|(copilot-swe-agent|chatgpt-codex-connector|cursor|devin-ai-integration|gemini-code-assist|google-labs-jules)\[bot\])@users\.noreply\.github\.com)>'
# Lines agents add to commit messages and PR bodies. Anchored to the start of
# the line, so prose and `quoted` examples about the rule pass.
AGENT_LINE="^[[:space:]]*co-authored-by:.*${AGENT_EMAIL}|^[^[:alnum:]\`]*generated (with|by) \[?(claude|codex|chatgpt|openai|copilot|github copilot|cursor|gemini|devin)|^[[:space:]]*claude-session:|^[[:space:]]*https://claude\.ai/code/session_"
SUBJECT_AIM=72
SUBJECT_MAX=100

scopes_re() {
  local s
  s="$(jq -r '(.commitScopes // []) | join("|")' "$config" 2>/dev/null)"
  printf '%s' "${s:-[a-z0-9-]+}"
}

check_config() {
  if [ ! -f "$config" ]; then err "config: $config não existe (rode .standards/install.sh)"; return; fi
  if ! jq empty "$config" 2>/dev/null; then err "config: $config não é JSON válido"; return; fi
  local k before=$errors
  for k in standardsVersion project.name project.repo commitScopes verify release production xrepo; do
    jq -e ".${k} != null" "$config" >/dev/null 2>&1 || err "config: falta a chave '${k}' em $config"
  done
  jq -e '(.commitScopes | type) == "array" and (.commitScopes | length) > 0' "$config" >/dev/null 2>&1 \
    || err "config: commitScopes precisa ser uma lista não vazia"
  jq -e '(.verifyRunsIn // "ci") | IN("ci", "local")' "$config" >/dev/null 2>&1 \
    || err "config: verifyRunsIn é \"ci\" ou \"local\""
  jq -e '(.requiredChecks // []) | type == "array" and all(type == "string" and length > 0)' "$config" >/dev/null 2>&1 \
    || err "config: requiredChecks é uma lista com os nomes dos checks obrigatórios"
  [ "$errors" -eq "$before" ] && ok "config: $config válido"
}

check_branch() { # head base
  local head="$1" base="$2" before=$errors
  case "$base" in
    main)
      if [[ "$head" =~ ^hotfix/${SEMVER}$ ]] || [ "$head" = "develop" ]; then :; else
        err "branch: só develop (release) e hotfix/X.Y.Z abrem PR para a main; '$head' deve ir para a develop"
      fi ;;
    develop)
      if [[ "$head" =~ ^hotfix/ ]]; then
        err "branch: hotfix vai para a main, não para a develop"
      elif [ "$head" = "main" ]; then
        # main is never up to date with develop, which the ruleset requires.
        err "branch: a main volta para a develop por uma branch chore/back-merge-X.Y.Z criada da develop (CONTRIBUTING, Release, passo 8)"
      elif [[ "$head" =~ ^claude/[A-Za-z0-9._/-]+$ ]] || [[ "$head" =~ ^dependabot/ ]]; then
        :   # branch do Claude Code na nuvem, Dependabot
      elif ! [[ "$head" =~ ^(${BRANCH_PREFIXES})/([0-9]+-)?[a-z0-9][a-z0-9.-]*$ ]]; then
        err "branch: '$head' fora do formato <prefixo>/<issue>-<slug> (prefixos: ${BRANCH_PREFIXES//|/, })"
      fi ;;
    *) err "branch: base '$base' não é develop nem main (PR empilhado? mude a base antes do merge)" ;;
  esac
  [ "$errors" -eq "$before" ] && ok "branch: $head → $base"
}

check_subject() { # label subject
  local what="$1" s="$2" sc type scope
  sc="$(scopes_re)"
  # Subjects that are not Conventional Commits on purpose.
  if [[ "$s" =~ ^(release|hotfix):\ v${SEMVER}$ ]] || [[ "$s" =~ ^Revert\ \" ]]; then return 0; fi
  if [[ "$s" =~ ^(fixup|squash|amend)! ]]; then err "$what: '$s' precisa de autosquash antes do merge"; return 0; fi

  if (( ${#s} > SUBJECT_MAX )); then err "$what: assunto com ${#s} caracteres (máximo ${SUBJECT_MAX}): $s"
  elif (( ${#s} > SUBJECT_AIM )); then warn "$what: assunto com ${#s} caracteres (alvo ${SUBJECT_AIM}): $s"; fi
  if [[ "$s" =~ \.$ ]]; then err "$what: assunto termina com ponto: $s"; fi

  if ! [[ "$s" =~ ^(${TYPES})(\(([^\)]*)\))?!?:\ [^[:space:]] ]]; then
    err "$what: fora do Conventional Commits (<tipo>(<escopo>): <assunto>; tipos: ${TYPES//|/, }): $s"; return 0
  fi
  type="${BASH_REMATCH[1]}"; scope="${BASH_REMATCH[3]}"
  if [ -z "$scope" ]; then
    if [[ "$type" =~ ^(${SCOPED_TYPES})$ ]]; then err "$what: '$type' exige escopo (${sc//|/, }): $s"; fi
  elif ! [[ "$scope" =~ ^(${sc})$ ]]; then
    err "$what: escopo '$scope' fora de commitScopes (${sc//|/, }): $s"
  fi
  return 0
}

check_title() { # title head base
  local title="$1" head="$2" base="$3" before=$errors
  if [ "$base" = "main" ]; then
    if [ "$head" = "develop" ]; then
      [[ "$title" =~ ^release:\ v${SEMVER}$ ]] || err "título: PR de release é 'release: vX.Y.Z', não '$title'"
    elif [[ "$head" =~ ^hotfix/(${SEMVER})$ ]]; then
      [ "$title" = "hotfix: v${BASH_REMATCH[1]}" ] || err "título: PR de hotfix é 'hotfix: v${BASH_REMATCH[1]}', não '$title'"
    fi
  else
    check_subject "título" "$title"
  fi
  [ "$errors" -eq "$before" ] && ok "título: $title"
}

check_commits() { # revisions, as git rev-list takes them
  local before=$errors n=0 s
  while IFS= read -r s; do
    [ -z "$s" ] && continue
    n=$((n+1))
    check_subject "commit" "$s"
  done < <(git log --no-merges --format='%s' "$@")
  [ "$errors" -eq "$before" ] && ok "commits: $n no intervalo, todos no formato"
}

# Agent attribution in a text on stdin; $1 names the text in the message.
check_agent_lines() {
  local what="$1" hits h
  hits="$(grep -iE -- "$AGENT_LINE" || true)"
  [ -z "$hits" ] && return 0
  while IFS= read -r h; do err "autoria: $what tem atribuição de agente: ${h%$'\r'}"; done <<< "$hits"
}

# Claude's cloud sessions add CLOUD_FOOTER to every PR body they write, on
# edits too, and cannot leave it out. It creates no contributor, so it only
# warns; everything else in AGENT_LINE is refused.
CLOUD_FOOTER='_Generated by [Claude Code](https://claude.ai/code)_'
check_body() {
  local before=$errors text rest
  text="$(tr -d '\r')"
  rest="$(grep -vxF -- "$CLOUD_FOOTER" <<< "$text" || true)"
  [ "$rest" = "$text" ] || warn "autoria: a descrição do PR tem o rodapé do Claude na nuvem; apague-o se quiser a mensagem do merge sem ele"
  check_agent_lines "a descrição do PR" <<< "$rest"
  [ "$errors" -eq "$before" ] && ok "autoria: descrição do PR sem atribuição de agente"
}

# Merges included: their message also reaches develop.
check_authorship() { # revisions, as git rev-list takes them
  local before=$errors n=0 sha who
  while IFS= read -r sha; do
    [ -z "$sha" ] && continue
    n=$((n+1))
    while IFS= read -r who; do
      if grep -qiE -- "$AGENT_EMAIL" <<< "$who"; then err "autoria: commit ${sha:0:7} é de um agente ($who); refaça com o seu nome (git commit --amend --reset-author)"; fi
    done < <(git show -s --format='%an <%ae>%n%cn <%ce>' "$sha" | sort -u)
    check_agent_lines "commit ${sha:0:7}" < <(git show -s --format=%B "$sha")
  done < <(git rev-list "$@")
  [ "$errors" -eq "$before" ] && ok "autoria: $n commit(s) sem agente como autor ou coautor"
}

# The message git hands to commit-msg. Merges and autosquash commits are fine
# here: the first are not Conventional Commits, and the second are refused at
# the push if they were not squashed.
check_message() { # file
  local text s
  text="$(sed '/^# -* >8 -*$/,$d' "$1" | grep -v '^#' || true)"
  s="$(sed -n '/[^[:space:]]/{p;q;}' <<< "$text")"
  [ -z "$s" ] && return 0
  if ! [[ "$s" =~ ^(Merge\ |(fixup|squash|amend)!\ ) ]]; then check_subject "commit" "$s"; fi
  check_agent_lines "a mensagem" <<< "$text"
}

# Unsigned commits are fine locally (the key may be out of reach), never on GitHub.
check_signatures() { # revisions, as git rev-list takes them
  local before=$errors n=0 sha header
  while IFS= read -r sha; do
    [ -z "$sha" ] && continue
    n=$((n+1)); header="$(git cat-file commit "$sha" | sed '/^$/q')"
    grep -q '^gpgsig' <<< "$header" || err "assinatura: commit ${sha:0:7} sem assinatura: $(git show -s --format=%s "$sha")"
  done < <(git rev-list "$@")
  [ "$errors" -eq "$before" ] && ok "assinatura: $n commit(s) assinados"
}

# stdin: "<local ref> <local sha> <remote ref> <remote sha>" per ref, from git.
# Checks the commits no branch of the remote has yet.
check_push() { # remote name (or URL)
  local lsha rref rsha branch base known="--remotes"
  if git remote | grep -xF -- "$1" >/dev/null; then known="--remotes=$1"; fi
  while read -r _ lsha rref rsha; do
    case "$rref" in refs/heads/*) branch="${rref#refs/heads/}" ;; *) continue ;; esac
    [[ "$lsha" =~ ^0+$ ]] && continue                 # deleting the branch
    case "$branch" in
      main|develop)
        # Creating the branch is the start of a project; after that, only PRs.
        [[ "$rsha" =~ ^0+$ ]] || err "push: a $branch só muda por PR (CONTRIBUTING, Fluxo de branches)"
        continue ;;
      hotfix/*) base=main ;;
      *) base=develop ;;
    esac
    check_branch "$branch" "$base"
    check_commits "$lsha" --not "$known"
    check_authorship "$lsha" --not "$known"
    check_signatures "$lsha" --not "$known"
    # The documents are read from the checkout, so only when it is what goes up.
    if [ "$lsha" = "$(git rev-parse HEAD)" ]; then check_config; check_bilingual; check_docs; check_dependabot; fi
  done
}

check_bilingual() {
  local before=$errors f pt en_h pt_h pairs=0
  for f in README.md CONTRIBUTING.md SECURITY.md; do
    pt="${f%.md}.pt-BR.md"
    [ -f "$f" ] || [ -f "$pt" ] || continue
    pairs=$((pairs+1))
    if [ ! -f "$f" ] || [ ! -f "$pt" ]; then err "idiomas: $f e $pt precisam existir juntos"; continue; fi
    en_h="$(grep -E '^#{1,4} ' "$f" | sed -E 's/^(#+).*/\1/' | tr '\n' ' ')"
    pt_h="$(grep -E '^#{1,4} ' "$pt" | sed -E 's/^(#+).*/\1/' | tr '\n' ' ')"
    if [ "$en_h" != "$pt_h" ]; then
      err "idiomas: $f e $pt têm estruturas de seção diferentes ($(grep -cE '^#{1,4} ' "$f") × $(grep -cE '^#{1,4} ' "$pt") títulos)"
    fi
  done
  [ "$errors" -eq "$before" ] && ok "idiomas: $pairs par(es) EN/PT com as mesmas seções"
}

# Private network addresses (RFC 1918) in tracked Markdown. Documentation
# addresses (192.0.2.x, 198.51.100.x, 203.0.113.x, RFC 5737) pass. A line that
# must keep one (rare) ends with "<!-- ip-ok -->".
check_docs() {
  local before=$errors hits h
  hits="$(git ls-files -z '*.md' 2>/dev/null | xargs -0 grep -HnE \
    '(^|[^0-9.])(10\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}|192\.168\.[0-9]{1,3}\.[0-9]{1,3}|172\.(1[6-9]|2[0-9]|3[01])\.[0-9]{1,3}\.[0-9]{1,3})([^0-9]|$)' \
    2>/dev/null | grep -v 'ip-ok -->' || true)"
  if [ -n "$hits" ]; then
    while IFS= read -r h; do err "dados sensíveis: IP de rede privada em Markdown: $(printf '%s' "$h" | cut -d: -f1-2)"; done <<< "$hits"
  fi
  [ "$errors" -eq "$before" ] && ok "dados sensíveis: nenhum IP de rede privada em Markdown"
}

# Every update block in .github/dependabot.yml sets cooldown.default-days to 7
# or more, so a version is proposed only a week after its release (security
# updates ignore the cooldown). No dependabot.yml: nothing to check.
check_dependabot() {
  local f="${DEPENDABOT_FILE:-.github/dependabot.yml}" before=$errors bad
  [ -f "$f" ] || { ok "dependabot: sem $f"; return; }
  bad="$(awk '
    function close_block() {
      if (eco != "" && (days == "" || days + 0 < 7)) print eco " (" (days == "" ? "sem cooldown" : days " dias") ")"
    }
    /^[[:space:]]*-[[:space:]]*package-ecosystem:/ {
      close_block(); eco = $0; sub(/.*package-ecosystem:[[:space:]]*/, "", eco); gsub(/["\047]/, "", eco)
      days = ""; next
    }
    /^[[:space:]]*default-days:/ { d = $0; sub(/.*default-days:[[:space:]]*/, "", d); sub(/[[:space:]#].*/, "", d); days = d }
    END { close_block() }
  ' "$f")"
  if [ -n "$bad" ]; then
    while IFS= read -r b; do err "dependabot: bloco $b — use cooldown.default-days: 7 ou mais (CONTRIBUTING, Dependências)"; done <<< "$bad"
  fi
  [ "$errors" -eq "$before" ] && ok "dependabot: todo bloco espera 7 dias ou mais"
}

case "${1:-}" in
  config)    check_config ;;
  branch)    check_branch "${2:?head}" "${3:?base}" ;;
  title)     check_title "${2:?title}" "${3:?head}" "${4:?base}" ;;
  subject)   b=$errors; check_subject "commit" "${2:?subject}"; [ "$errors" -eq "$b" ] && ok "commit: ${2}" ;;
  commits)   check_commits "${2:?base}..${3:?head}" ;;
  authorship) check_authorship "${2:?base}..${3:?head}" ;;
  message)   check_message "${2:?file}" ;;
  push)      check_push "${2:?remote}" ;;
  body)      check_body ;;
  bilingual) check_bilingual ;;
  docs)      check_docs ;;
  dependabot) check_dependabot ;;
  all-local) check_config; check_bilingual; check_docs; check_dependabot ;;
  *) sed -n '2,23p' "$0"; exit 2 ;;
esac
[ "$errors" -eq 0 ]
