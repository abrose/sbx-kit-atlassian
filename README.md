# sbx-kit-atlassian

A [Docker Sandboxes](https://docs.docker.com/ai/sandboxes/) kit (schema 3, mixin) for people who run a coding agent in
an sbx sandbox and want it to work with one or two Atlassian Cloud sites. With this kit, `acli` (Jira) and `twg`
(Confluence, Jira and Rovo search) work in the sandbox. The API token stays on the Mac side of the sbx proxy: the proxy
sets the login on each request, and the VM holds no token.

> [!WARNING]
> An Atlassian API token holds the **full rights of the account**. The proxy sets it on **every request** to the
> listed hosts, whatever the VM sends, so every process in the VM acts as you there. `api.atlassian.com` serves
> every site of the account, also sites of other organizations. See [docs/security.md](docs/security.md).
>
> The text of a Jira issue, a Confluence page or a comment is **untrusted input**. An agent that reads it can get an
> instruction from a stranger.

## What you get

- `acli` from the signed apt repo of Atlassian, logged in to each site at each start.
- `twg` 1.6.1, pinned and checked against its SHA-256. The kit does not run the vendor install script and does not
  record the terms consent of `twg`.
- The `twg` skills for Claude: `twg`, `twg-jira`, `twg-confluence`. The skill `twg-setup` is quarantined: it would
  upgrade twg, log it in or record the consent.
- A `twg` wrapper that keeps twg's site cache fresh, so twg keeps working in a sandbox that runs for days.
- Instructions for the agent: the sites, which tool for which task, and the rules below.
- Network rules: the sites, `api.atlassian.com` and `teamwork-graph.atlassian.com` over HTTPS only.

## The token

1. Make a plain API token (not a scoped one) at <https://id.atlassian.com/manage-profile/security/api-tokens>. Give it a
   short expiry.
2. Store it in a secret store on the Mac, for example `gopass insert sbx/atlassian-token`.
3. Revoke it when you leave the project or the token leaks.

One token serves every site of the account. The account must be the same on both sites (one email).

## The project file

```yaml
schemaVersion: "1"
agent: claude
kits:
  - docker.io/sbx/claude:latest
  - source: git+https://github.com/abrose/sbx-kit-atlassian.git   # newest commit of main; add #ref=<sha> to keep one
    args:
      site: <site>                      # for example example.atlassian.net
      site2: <site2>                    # optional: a second site of the same account
      email: <email>                    # the email of the Atlassian account
sandboxOptions:
  template: sbx-stack-base:1
  skills: "off"                         # the kit installs twg's skills into ~/.claude/skills
# The approval of the kit credential. The service name is the kit arg "service" (default atlassian).
bindings:
  atlassian:
    apiKey:
      domains: [<site>, <site2>, api.atlassian.com]
secrets:
  atlassian:
    command: /opt/homebrew/bin/gopass show -o sbx/atlassian-token
    snapshot: true
```

- **One site:** leave out `site2`, and leave `<site2>` out of `domains`.
- The `bindings` entry approves the credential for the hosts. Without it the proxy sets no login, and every request
  gets 401. The startup log then says `acli login: failed` (see [docs/how-it-works.md](docs/how-it-works.md)).
- The `secrets` entry tells sbx where the token comes from. `snapshot: true` reads it once, at create time.
- The create runs in **your own terminal**, because sbx asks you to approve the network rules and the binding.
- With `sandboxOptions.skills` not `"off"`, `~/.claude/skills` is the Mac's skill store and read-only: the kit then
  skips twg's skills and logs a line. The create still works.

## A new token

With `snapshot: true`, sbx stores the token at create time and does not read it again. A new token needs a new
sandbox: store the new token, remove the sandbox, and create it again. The sbx docs describe a `command` without
`snapshot`, which sbx runs again when its cache ends (55 minutes by default); this kit has not tested that form.

## Args

| Arg | Required | Meaning |
|---|---|---|
| `site` | yes | The site host, `<name>.atlassian.net`. twg uses it by default (`TWG_SITE`) |
| `site2` | no | A second site host of the same account. Default `api.atlassian.com`: no second site |
| `email` | yes | The email of the Atlassian account, the username of the Basic login. No space, no quote |
| `service` | no | The name of the kit credential. The project file binds the token to it. Default `atlassian` |

The args `twgAuthDisabled` and `twgUpdateCheck` are fixed (`1`, `0`): twg sends no login of its own and does not look
for updates.

## Network rules

| Phase | Hosts | Methods and paths |
|---|---|---|
| install | `acli.atlassian.com`, `teamwork-graph.atlassian.com` | `GET`, `HEAD` |
| runtime | `site`, `site2`, `api.atlassian.com`, `teamwork-graph.atlassian.com` | all |
| runtime | `acli.atlassian.com` (acli's version check) | `GET`, `HEAD` |
| runtime, denied | port 80 of `site`, `site2`, `api.atlassian.com` | all |

Atlassian's analytics host and Sentry stay closed. Neither CLI needs them.

## Limits

- **No Rovo deep search.** It needs an OAuth login of twg, and the kit uses the API token.
- **A second site of another organization:** use `TWG_SITE=<site2> twg ...`. `twg --site` refuses a site of another
  organization.
- **Two sites at most** per sandbox.
- **arm64 only** (Apple silicon). The twg download is the arm64 build.

## Check

```bash
sbx kit validate . --kit-arg site=example.atlassian.net --kit-arg email=a@example.test
bash tests/check.sh
```

The check needs no token. See [docs/testing.md](docs/testing.md) for the check and the live test on real sites.

## More

- [docs/how-it-works.md](docs/how-it-works.md): the hooks, the credential and the rules.
- [docs/security.md](docs/security.md): what the token can do from the VM.
- [docs/testing.md](docs/testing.md): the check and the live test.

## License

MIT, see [LICENSE](LICENSE).
