# How the kit works

The F-numbers name facts that a probe proved in a real sandbox. They are in `docs/facts.md` of the repo
`sbx-kit-builder`.

```mermaid
flowchart LR
  subgraph VM[sandbox VM]
    acli[acli: token 'proxy-managed']
    twg[twg: TWG_AUTH_DISABLED=1]
  end
  proxy[sbx proxy on the Mac]
  store[(secret store: gopass)]
  site[site, site2]
  api[api.atlassian.com]
  acli --> proxy
  twg --> proxy
  store -- at create, snapshot --> proxy
  proxy -- Basic email:token --> site
  proxy -- Basic email:token --> api
```

## The credential

The kit declares one `credential@1` with three `inject` entries: `site`, `site2` and `api.atlassian.com`. Each entry
has `scheme: basic` and the `email` arg as the username. The project file binds the credential to those hosts and
names the token command. The proxy then sets `Authorization: Basic base64(<email>:<token>)` on each request to them
and replaces the client's own header (F69). The VM sees a fixed value in `SBX_ATLASSIAN_TOKEN`, never the token.

With `site2` at its default, `api.atlassian.com` has two entries. The first one applies, and both are the same
(F65).

## Install hooks (at create)

1. acli from the signed apt repo of Atlassian. Only the acli list is updated. `HOME=/root acli --version` keeps acli
   from making a root-owned config folder under the agent's home (F68).
2. twg 1.6.1 from `teamwork-graph.atlassian.com`, checked against its SHA-256, into
   `/usr/local/libexec/sbx-kit-atlassian/twg`. The vendor script is not run: its last step records the terms consent
   (F62).
3. The log file `/var/log/sbx-kit-atlassian.log`, owned by agent.
4. twg's skills for Claude, `twg skills install --agent claude` as agent. They ship in the binary: no network (F70).
   Then `twg skills quarantine twg-setup --yes`: that skill installs, upgrades and logs in twg. With a read-only
   `~/.claude/skills` (sbx's default skill mount), the hook logs a line and the create goes on.

## The recipe: the twg wrapper

`atlassian.dockerfile` ships two scripts from `files/usr/local/bin`:

- `sbx-atlassian-cache [--max-age <seconds>] <site>...` writes twg's tenant cache entries of each site (below). It
  prints `<site> tenant cache: ok`, `fresh` or `failed (<reason>)`, and logs `ok` only when every entry is written.
- `twg` is the wrapper on `PATH`. twg 1.6.1 keeps a cache entry 24 hours. After that it looks the site up on a path
  that the sbx proxy blocks, and fails with "Could not resolve site". So the wrapper refreshes the entry of the site
  in `TWG_SITE` when it is older than 20 hours, then runs the pinned twg.

A create from a template runs these again (F59). An installed acli and the pinned twg stay.

## Startup hook (at each start)

For `site`, and for `site2` when it is not `api.atlassian.com`:

1. **twg's tenant cache.** `sbx-atlassian-cache <site>` reads the cloud id from `https://<site>/_edge/tenant_info`
   and writes it to `~/.config/twg/tenant-contexts/`. twg then needs no lookup of its own (F62).
2. **acli's login.** `acli jira auth login --site <site> --email <email> --token` with the fixed word
   `proxy-managed` as the token. The proxy sets the real login (F69).

Then it switches acli back to `site`. Each step writes one line to `/var/log/sbx-kit-atlassian.log`:

```text
sbx-kit-atlassian: <site> tenant cache: ok
sbx-kit-atlassian: <site> acli login: ok
sbx-kit-atlassian: <site> acli login: failed (Error: Unauthorized)
```

The reason is acli's own last line. acli 1.3.43 words a 401 `Unauthorized`; older versions said
`authentication failed`.

A failed step does not stop the start. A failed login means that the proxy set no valid login: check the binding and
the token.

## Env

| Variable | Value | Why |
|---|---|---|
| `TWG_SITE` | `site` | twg's default site |
| `TWG_AUTH_DISABLED` | `1` | twg sends no `Authorization`; the proxy sets it (F69) |
| `TWG_BACKGROUND_UPDATE_CHECK` | `0` | no update check to a closed host |

## Rules

See the table in the README. Port 80 is denied on the hosts that get the login, so it never goes out in clear text.

## The second site

The two sites can be in two Atlassian organizations. `twg --site <site2>` then fails with
`TWG_TARGET_OUTSIDE_DEFAULT_ORG`; `TWG_SITE=<site2> twg ...` works (F68). acli switches with
`acli jira auth switch --site <site2> --email <email>`.
