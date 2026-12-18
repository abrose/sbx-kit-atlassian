# Testing

## `tests/check.sh` - no token

```bash
bash tests/check.sh          # KEEP=1 leaves the sandboxes for a look after a failure
```

It needs the base image `sbx-stack-base:1` (run `build.sh` in `sbx-stack-base` first). It uses the public site
`ecosystem.atlassian.net`, binds no credential and sets no secret. It creates `check-atlassian` from
`tests/sbxenv.yaml` and `check-atlassian-mount` from `tests/sbxenv-mount.yaml`, and removes both.

### What it covers

- The descriptor on the Mac: the args validate; an email with `+` and dots passes; an email with a space or a quote
  and a `site2` outside `atlassian.net` fail.
- The installs: acli runs for agent, twg is 1.6.1.
- The env: `TWG_AUTH_DISABLED`, `TWG_SITE`, `TWG_BACKGROUND_UPDATE_CHECK`, `SBX_ATLASSIAN_TOKEN`, and no Atlassian
  token.
- The rules: the site answers; `api.atlassian.com` is reached; plain HTTP to the site and another `atlassian.net`
  site get the proxy's 403. acli's version check: the policy log of the run holds no blocked request to
  `acli.atlassian.com` (from the create's acli login and `acli --version`), and the host is reached at run time.
- twg's skills: installed for twg and for Claude; `twg-setup` quarantined; no Claude setting runs a transcript upload.
- The agent context: the site, `TWG_SITE=`, a bounded JQL, and no new twg or `twg consent`.
- twg's tenant cache: with entries backdated by 25 hours, twg still resolves the site and the wrapper refreshes the
  entry; an entry that cannot be written gives a `failed` line, not `ok`.
- The startup hook: the log file (agent, 644, printable text); the tenant cache line `ok` and two cache files; the
  acli login line `failed (Error: Unauthorized)` (acli before 1.3.43: `authentication failed`), the 401 of the site
  with no binding; no line for `site2`
  at its default. After a stop and a start: a second pair of lines, a newer cache entry, acli's config still owned by
  agent.
- The default skill mount (`check-atlassian-mount`): the create works, and the log says the skills are skipped.

The login path with a token is not covered here. The live test covers it.

## `tests/live.sh` - with a real token

The owner runs it: it creates a sandbox from a project file with a binding and a secret. The site names and the
email come from the env and never stand in a file of the repo. The project file goes to `tests/out/` (git-ignored).
The output masks the sites and the email, and shows any other `atlassian.net` site (a domain that a global binding
kept from an earlier run) as `<other-site>`.

```bash
LIVE_SITE=<name>.atlassian.net LIVE_SITE2=<name2>.atlassian.net LIVE_EMAIL=<email> bash tests/live.sh up
bash tests/live.sh run
bash tests/live.sh restart   # a stop and a start: one more "acli login: ok" per site, then the checks again
bash tests/live.sh rm
```

- `LIVE_SITE2` empty: the one-site form (`site2` at its default).
- `LIVE_TOKEN_PATH`: the gopass path of the token, default `sbx/atlassian-probe-token`.

### What it covers

- No Atlassian token in the env of the VM.
- On each site: `/rest/api/3/myself` answers 200 with no header (the proxy sets the login).
- The startup log has `acli login: ok` for each site.
- On each site: acli lists projects and runs a bounded search, after `acli jira auth switch`.
- On each site, by `TWG_SITE`: twg `whoami`, `confluence space list` and `jira workitem query`.
- The one-site form: the same on `site`, and `api.atlassian.com/graphql` answers 200 (two `inject` entries on one
  domain).
