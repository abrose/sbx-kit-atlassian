#!/usr/bin/env bash
# The live test on real Atlassian sites, with a real token. The owner runs it, in a terminal with gopass unlocked:
# the create binds the kit credential, and sbx asks to approve it. The sites and the email come from the env and
# never stand in a file of the repo: the project file goes to tests/out/ (git-ignored), and the output masks them.
#
#   LIVE_SITE=<name>.atlassian.net [LIVE_SITE2=<name2>.atlassian.net] LIVE_EMAIL=<email> bash tests/live.sh up
#   bash tests/live.sh run       (the checks; can run again)
#   bash tests/live.sh restart   (a stop and a start, a new acli login per site, then the checks again)
#   bash tests/live.sh rm        (removes the sandbox and lists the secrets left)
#
# LIVE_SITE2 empty: the one-site form (site2 at its default). LIVE_TOKEN_PATH: the gopass path of the token, default
# sbx/atlassian-probe-token. The output holds no Jira or Confluence content: exit codes, statuses and counts only.
# shellcheck disable=SC2016 # the vm commands expand their variables in the sandbox
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
name=live-atlassian
out_dir=$repo/tests/out
env_file=$out_dir/sbxenv.yaml
site_re='^[a-z0-9][a-z0-9-]*\.atlassian\.net$'
email_re='^[^[:space:]@'\''"]+@[^[:space:]@'\''"]+$'

usage() {
  sed -n '6,9p' "$0" | sed 's/^# *//' >&2
  exit 2
}

# mask: the sites and the email of the run become <site1>, <site2> and <email>. Any other site becomes
# <other-site>: sbx prints the domains that a global binding kept from an earlier run (one-site after two-site).
mask() {
  local line
  while IFS= read -r line; do
    [ -z "${EMAIL:-}" ] || line=${line//"$EMAIL"/<email>}
    [ -z "${SITE2:-}" ] || line=${line//"$SITE2"/<site2>}
    [ -z "${SITE:-}" ] || line=${line//"$SITE"/<site1>}
    printf '%s\n' "$line"
  done | sed -E 's/[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.atlassian\.net/<other-site>/g'
}

# vm_checks: runs in the VM by bash, with the values in ~/.live-atlassian.env (written by "up")
vm_checks() {
  set -u
  # shellcheck source=/dev/null # written by "up" in the VM
  . "$HOME/.live-atlassian.env"
  local jql="created >= -30d order by created DESC" fails=0 s rc out=/tmp/live.out
  ok() { echo "PASS $1"; }
  no() {
    echo "FAIL $1"
    fails=$((fails + 1))
  }
  # step <what> <command...>: the command must exit 0; a failure shows its last 3 lines
  step() {
    local what=$1
    shift
    if "$@" >"$out" 2>&1; then ok "$what"; else
      no "$what (rc=$?)"
      tail -3 "$out" | sed 's/^/     /'
    fi
  }
  # test_that <what> <command...>: the command must exit 0; no output
  test_that() {
    local what=$1
    shift
    if "$@" >/dev/null 2>&1; then ok "$what"; else no "$what"; fi
  }
  code() { curl -s -m 30 -o /dev/null -w '%{http_code}' "$@"; }
  test_that "no Atlassian token in the env" sh -c '! env | grep -q ATATT'
  for s in "$SITE" ${SITE2:+"$SITE2"}; do
    echo "== $s"
    test_that "$s: /myself 200 with no header" [ "$(code "https://$s/rest/api/3/myself")" = 200 ]
    test_that "$s: the startup hook logged acli in" \
      grep -qxF "sbx-kit-atlassian: $s acli login: ok" /var/log/sbx-kit-atlassian.log
    step "$s: acli switch" acli jira auth switch --site "$s" --email "$EMAIL"
    step "$s: acli project list" acli jira project list --limit 5
    step "$s: acli bounded search" acli jira workitem search --jql "$jql" --limit 1
    step "$s: twg whoami" env TWG_SITE="$s" twg whoami -o json
    step "$s: twg confluence space list" env TWG_SITE="$s" twg confluence space list --limit 1 -o json
    step "$s: twg jira workitem query" env TWG_SITE="$s" twg jira workitem query --jql "$jql" -o json
  done
  echo "== api.atlassian.com"
  rc=$(code -X POST -H 'Content-Type: application/json' -d '{"query":"{ me { user { accountId } } }"}' \
    https://api.atlassian.com/graphql)
  test_that "api.atlassian.com/graphql 200 with no header (got $rc)" [ "$rc" = 200 ]
  acli jira auth switch --site "$SITE" --email "$EMAIL" >/dev/null 2>&1 || true
  rm -f "$out"
  echo "== $fails failed"
  [ "$fails" = 0 ]
}

up() {
  [[ ${LIVE_SITE:-} =~ $site_re ]] || usage
  [[ -z ${LIVE_SITE2:-} || ($LIVE_SITE2 =~ $site_re && $LIVE_SITE2 != "$LIVE_SITE") ]] || usage
  [[ ${LIVE_EMAIL:-} =~ $email_re ]] || usage
  local token_path=${LIVE_TOKEN_PATH:-sbx/atlassian-probe-token} gopass domains site2_arg=""
  [[ $token_path =~ ^[A-Za-z0-9/_.-]+$ ]] || usage
  gopass=$(command -v gopass) || { echo "live.sh: no gopass on PATH" >&2; exit 2; }
  SITE=$LIVE_SITE SITE2=${LIVE_SITE2:-} EMAIL=$LIVE_EMAIL
  domains="\"$LIVE_SITE\", api.atlassian.com"
  if [ -n "$SITE2" ]; then
    domains="\"$LIVE_SITE\", \"$LIVE_SITE2\", api.atlassian.com"
    site2_arg="      site2: \"$LIVE_SITE2\""
  fi
  mkdir -p "$out_dir"
  {
    printf '%s\n' \
      '# Written by tests/live.sh up; names the sites, so it stays in the ignored tests/out/ folder.' \
      'schemaVersion: "1"' \
      'agent: claude' \
      'kits:' \
      '  - docker.io/sbx/claude:latest' \
      '  - source: ../..' \
      '    args:' \
      "      site: \"$LIVE_SITE\""
    [ -z "$site2_arg" ] || printf '%s\n' "$site2_arg"
    printf '%s\n' \
      "      email: \"$LIVE_EMAIL\"" \
      'sandboxOptions:' \
      '  template: sbx-stack-base:1' \
      '  pullPolicy: never' \
      '  skills: "off"' \
      'bindings:' \
      '  atlassian:' \
      '    apiKey:' \
      "      domains: [$domains]" \
      'secrets:' \
      '  atlassian:' \
      "    command: $gopass show -o $token_path" \
      '    snapshot: true'
  } >"$env_file"
  echo "wrote tests/out/sbxenv.yaml ($([ -n "$SITE2" ] && echo two sites || echo one site))"
  sbx env rm --force --no-input --name "$name" "$env_file" >/dev/null 2>&1 || true
  local start=$SECONDS rc=0
  echo "$ sbx env create --force --no-input --name $name tests/out/sbxenv.yaml"
  sbx env create --force --no-input --name "$name" "$env_file" 2>&1 | mask || rc=$?
  printf '[rc=%s] [create took %ss]\n' "$rc" "$((SECONDS - start))"
  [ "$rc" = 0 ] || exit 1
  sbx exec "$name" bash -c 'umask 077; printf "SITE=%q\nSITE2=%q\nEMAIL=%q\n" "$1" "$2" "$3" >"$HOME/.live-atlassian.env"' \
    _ "$SITE" "$SITE2" "$EMAIL"
  echo "wrote ~/.live-atlassian.env in $name"
}

run() {
  local rc=0
  load
  echo "== $name ($([ -n "$SITE2" ] && echo two sites || echo one site))"
  sbx exec "$name" bash -c "$(declare -f vm_checks); vm_checks" 2>&1 | mask || rc=$?
  echo "$ sbx policy log $name (masked, blocked hosts)"
  sbx policy log "$name" 2>&1 | mask | sed -n '/BLOCKED/,/ALLOWED/p' | sed '$d'
  return "$rc"
}

# restart: a stop and a start; each site gets one more "acli login: ok" line, then the checks run again
restart() {
  local s before after fails=0 counts=()
  load
  # bash 3.2 on the Mac: no associative arrays; the counts follow the order of the sites
  for s in "$SITE" ${SITE2:+"$SITE2"}; do
    counts+=("$(oks "$s")")
  done
  echo "$ sbx stop $name; sbx exec $name true"
  sbx stop "$name" >/dev/null 2>&1 || true
  sbx exec "$name" true
  for s in "$SITE" ${SITE2:+"$SITE2"}; do
    before=${counts[0]} after=$(oks "$s")
    counts=("${counts[@]:1}")
    if [ "$after" = $((before + 1)) ]; then echo "PASS $s: the start logged acli in again" | mask; else
      echo "FAIL $s: the start logged acli in again ($before, then $after ok lines)" | mask
      fails=$((fails + 1))
    fi
  done
  run && [ "$fails" = 0 ]
}

# oks <site>: the count of "acli login: ok" lines of the site in the kit log
oks() {
  sbx exec "$name" grep -cxF "sbx-kit-atlassian: $1 acli login: ok" /var/log/sbx-kit-atlassian.log || true
}

# load: the sites and the email of the run, from the VM
load() {
  SITE=$(sbx exec "$name" bash -c '. "$HOME/.live-atlassian.env"; printf %s "$SITE"')
  SITE2=$(sbx exec "$name" bash -c '. "$HOME/.live-atlassian.env"; printf %s "$SITE2"')
  EMAIL=$(sbx exec "$name" bash -c '. "$HOME/.live-atlassian.env"; printf %s "$EMAIL"')
}

remove() {
  [ -f "$env_file" ] || { echo "live.sh: no tests/out/sbxenv.yaml" >&2; exit 2; }
  sbx env rm --force --no-input --name "$name" "$env_file" 2>&1 | tail -1
  sbx secret ls 2>&1 | grep -i -e atlassian -e "$name" || echo "no secret of $name left"
}

case "${1:-}" in
  up) up ;;
  run) run ;;
  restart) restart ;;
  rm) remove ;;
  *) usage ;;
esac
