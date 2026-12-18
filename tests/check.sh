#!/usr/bin/env bash
# Creates the sandbox check-atlassian from tests/sbxenv.yaml, asserts with sbx exec and on the Mac, and removes it.
# It needs no token: it uses the public site ecosystem.atlassian.net (F62), binds no credential and sets no secret.
# The login path with a real token is the owner's live test (tests/live.sh). Run build.sh in sbx-stack-base first.
# KEEP=1 leaves the sandbox for a look after a failure.
# The single-quoted check commands expand in the sandbox's shell, not here.
# shellcheck disable=SC2016
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
name=check-atlassian
env_file=$repo/tests/sbxenv.yaml
mount=check-atlassian-mount
mount_file=$repo/tests/sbxenv-mount.yaml
site=ecosystem.atlassian.net
log=$(mktemp)
fails=0
# The policy log of sbx is kept for the sandbox name, over each remove and create: only entries from now on count.
started=$(date +%FT%T)

remove_all() {
  sbx env rm --force --no-input --name check-atlassian "$env_file" >/dev/null 2>&1 || true
  sbx env rm --force --no-input --name "$mount" "$mount_file" >/dev/null 2>&1 || true
}

cleanup() {
  [ -n "${KEEP:-}" ] || remove_all
  rm -f "$log"
}
trap cleanup EXIT

pass() { echo "PASS $1"; }

fail() {
  echo "FAIL $1"
  fails=$((fails + 1))
}

# check <what> <sh script>: the script runs in the sandbox
check() {
  if sbx exec "$name" sh -c "$2" >>"$log" 2>&1; then
    pass "$1"
  else
    fail "$1"
  fi
}

# mac <what> <command...>: the command runs on the Mac
mac() {
  local what=$1
  shift
  if "$@" >>"$log" 2>&1; then
    pass "$what"
  else
    fail "$what"
  fi
}

# mac_fails <what> <command...>: the command must fail on the Mac
mac_fails() {
  local what=$1
  shift
  if "$@" >>"$log" 2>&1; then
    fail "$what"
  else
    pass "$what"
  fi
}

# The status pair of a request through the sbx proxy: "<http code> <CONNECT code>". The proxy refuses a host with a
# 403, as the answer to CONNECT (HTTPS) or to the request itself (plain HTTP).
status='curl -s -m 20 -o /dev/null -w "%{http_code} %{http_connect}"'
reached() { check "$1" "s=\$($status $2); echo \"$2: \$s\"; case \"\$s\" in 000*|403*|*\ 403) exit 1;; esac"; }
blocked() { check "$1" "s=\$($status $2); echo \"$2: \$s\"; case \"\$s\" in 403*|*\ 403) exit 0;; esac; exit 1"; }

validate() {
  sbx kit validate "$repo" --kit-arg site=example.atlassian.net "$@"
}

echo "== the descriptor (Mac)"
mac "the kit validates with the check's args" validate --kit-arg email=a@example.test
mac "an email with a plus and dots passes" validate --kit-arg email=a.b+c@example.test
mac_fails "an email with a space fails" validate --kit-arg 'email=a b@x.y'
mac_fails "an email with a quote fails" validate --kit-arg "email=a'b@x.y"
mac_fails "a site2 outside atlassian.net fails" validate --kit-arg email=a@example.test --kit-arg site2=evil.example.com

echo "== create $name"
if ! sbx env create --force --no-input --name "$name" "$env_file" >"$log" 2>&1; then
  tail -20 "$log"
  echo "FAIL create $name"
  exit 1
fi

kit_log=/var/log/sbx-kit-atlassian.log
# The tenant cache of twg: one folder per GraphQL endpoint, one file per key (the site and its cloud id)
tenant_dir='$HOME/.config/twg/tenant-contexts/$(printf %s https://api.atlassian.com/graphql | sha256sum | cut -c1-64)'

# startup <n> <suffix>: the startup hook ran <n> times. With no binding the site answers 401, so acli's login fails;
# the tenant cache needs no login. site2 is at its default, api.atlassian.com, and gets no line.
startup() {
  local n=$1 s=$2
  check "the kit log is owned by agent, mode 644$s" "[ \"\$(stat -c '%U %a' $kit_log)\" = 'agent 644' ]"
  check "$n tenant cache line(s) for the site, ok$s" \
    "[ \"\$(grep -c '^sbx-kit-atlassian: $site tenant cache: ok\$' $kit_log)\" = $n ]"
  # The 401 of the site, not any other failure (a root-owned config gives "permission denied", F68). The kit installs
  # the newest acli: 1.3.43 words the 401 "Unauthorized", older ones "authentication failed".
  check "$n acli login line(s) for the site, failed with the site's 401$s" \
    "[ \"\$(grep -c -E '^sbx-kit-atlassian: $site acli login: failed \\(Error: (authentication failed|Unauthorized)\\)\$' \
      $kit_log)\" = $n ]"
  check "the kit log holds only printable text (no spinner of acli)$s" "! LC_ALL=C grep -q '[^[:print:]]' $kit_log"
  check "no line for api.atlassian.com (site2 at its default)$s" "! grep -q api\\.atlassian\\.com $kit_log"
  check "two tenant cache files with a cloud id$s" \
    "[ \"\$(grep -l '\"cloudId\":\"[^\"]\{1,\}\"' $tenant_dir/*.json | wc -l)\" = 2 ]"
  check "acli's config is absent or owned by agent$s" \
    '[ ! -e "$HOME/.config/acli" ] || [ -z "$(find "$HOME/.config/acli" ! -user agent)" ]'
}

echo "== installs"
check "acli runs for agent" 'acli --version'
# acli's own version check ran at the create (the startup hook's login) and at acli --version: the log of this run
# holds no blocked entry for its host.
policy=$(sbx policy log "$name" --json --limit 0 2>>"$log" || true)
if jq -e --arg started "$started" \
  '[.blocked[]? | select(.last_seen >= $started) | .host] | index("acli.atlassian.com:443") == null' \
  <<<"$policy" >/dev/null 2>&1; then
  pass "the policy log blocked no request of acli to acli.atlassian.com"
else
  fail "the policy log blocked no request of acli to acli.atlassian.com"
fi
check "twg is 1.6.1" 'twg --version | grep -q "1\.6\.1"'

echo "== env"
check "TWG_AUTH_DISABLED is 1" '[ "${TWG_AUTH_DISABLED:-}" = 1 ]'
check "TWG_SITE is the site" "[ \"\${TWG_SITE:-}\" = $site ]"
check "TWG_BACKGROUND_UPDATE_CHECK is 0" '[ "${TWG_BACKGROUND_UPDATE_CHECK:-}" = 0 ]'
check "SBX_ATLASSIAN_TOKEN is set" '[ -n "${SBX_ATLASSIAN_TOKEN:-}" ]'
check "the env holds no Atlassian token" '[ "$(env | grep -c ATATT)" = 0 ]'

echo "== network rules"
check "the site answers 200" \
  "[ \"\$(curl -s -m 20 -o /dev/null -w '%{http_code}' https://$site/_edge/tenant_info)\" = 200 ]"
reached "api.atlassian.com is reached" "-X POST https://api.atlassian.com/graphql"
blocked "plain HTTP to the site is blocked" "http://$site/"
blocked "another atlassian.net site is blocked" "https://other-site-f.atlassian.net/"
reached "acli.atlassian.com is reached at run time" "https://acli.atlassian.com/linux/deb/dists/stable/Release"

echo "== twg skills"
check "the kit log says the twg skills are installed" "grep -qx 'sbx-kit-atlassian: twg skills: ok' $kit_log"
for skill in twg twg-jira twg-confluence; do
  # Not 'twg skills list': it names the skills of the bundle also before an install.
  check "twg installed the skill $skill" "[ -f \"\$HOME/.config/twg/skills/$skill/SKILL.md\" ]"
  check "Claude finds the skill $skill" "[ -f \"\$HOME/.claude/skills/$skill/SKILL.md\" ]"
done
check "no Claude setting runs a transcript upload" \
  '! grep -q -s session-transcript "$HOME/.claude/settings.json" "$HOME/.claude/settings.local.json"'
# twg-setup installs, upgrades and logs in twg: against the pinned twg, the proxy's login and the owner's consent.
check "the skill twg-setup is quarantined" \
  '[ ! -e "$HOME/.claude/skills/twg-setup" ] &&
   twg skills list -o json | jq -e "[.. | objects | select(.name? == \"twg-setup\") | .quarantined] | any"'

echo "== agent context"
ctx='f=$(grep -lsx "# Atlassian" "$HOME"/.claude/kits-agent-context/*.md) && [ -n "$f" ]'
check "the agent context of the kit is there" "$ctx"
check "the agent context names the site" "$ctx && grep -qF '\`$site\`' \$f"
check "the agent context says how to reach the second site" "$ctx && grep -qF 'TWG_SITE=' \$f"
check "the agent context gives a bounded JQL" "$ctx && grep -qF 'created >= -30d' \$f"
check "the agent context forbids twg consent and a new twg" "$ctx && grep -qF 'twg consent' \$f && grep -qi 'pinned' \$f"

# The fetch time of the site's cache entry, in ms
fetched_at="jq -r .cloudIdFetchedAt $tenant_dir/\$(printf %s $site | sha256sum | cut -c1-64).json"

echo "== twg's tenant cache"
# twg keeps an entry 24 hours, then looks the site up on a path the sbx proxy blocks (twg 1.6.1). The kit's twg
# wrapper refreshes an entry older than 20 hours before it runs twg.
check "twg resolves the site with a cache entry of 25 hours ago" \
  "for f in $tenant_dir/*.json; do t=\$(( (\$(date +%s) - 90000) * 1000 ));
     jq -c --argjson t \$t '.cloudIdFetchedAt = \$t | .fetchedAt = \$t' \$f >\$f.new && mv \$f.new \$f; done
   twg confluence space list --limit 1 -o json >/tmp/twg.out 2>&1
   ! grep -q 'Could not resolve site' /tmp/twg.out &&
   [ \$(( \$(date +%s) * 1000 - \$($fetched_at) )) -lt 600000 ]"
check "a cache entry that cannot be written gives a failed line, not ok" \
  "chmod a-w $tenant_dir; out=\$(sbx-atlassian-cache $site); chmod u+w $tenant_dir; echo \"\$out\";
   [ \"\$out\" != '$site tenant cache: ok' ] && echo \"\$out\" | grep -q '^$site tenant cache: failed ('"

echo "== startup hook"
startup 1 ""
{
  sbx exec "$name" sh -c "$fetched_at >\$HOME/.check-fetched-at" || true
  sbx stop "$name" || true
  sbx exec "$name" true || true
} >>"$log" 2>&1
startup 2 " (after stop and start)"
check "the start rewrote the tenant cache" "[ \$($fetched_at) -gt \$(cat \$HOME/.check-fetched-at) ]"

# sbx's default skill mount: ~/.claude/skills is the Mac's skill store, read-only (F70). The create must not fail.
echo "== create $mount (the default skill mount)"
if sbx env create --force --no-input --name "$mount" "$mount_file" >>"$log" 2>&1; then
  pass "a create with the default skill mount works"
  name=$mount
  check "the kit log says the skills are skipped on a read-only target" \
    "grep -q '^sbx-kit-atlassian: twg skills: skipped (' $kit_log"
  name=check-atlassian
else
  fail "a create with the default skill mount works"
fi

[ "$fails" -eq 0 ] || { echo "== $fails failed; the log:"; tail -40 "$log"; }
[ "$fails" -eq 0 ]
