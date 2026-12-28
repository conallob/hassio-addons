# Home Assistant Add-on: agentgateway

## Overview

[agentgateway](https://agentgateway.dev) is a Rust gateway for MCP and A2A
traffic. This add-on runs it so that several MCP servers can sit behind one
hostname:

- **One endpoint, many backends.** Each backend gets its own path, for example
  `/service-a/mcp` and `/service-b/mcp`. A path can also federate several
  servers into one tool list, with tool names prefixed by the target name
  (`device-1_some_tool`).
- **Callers authenticate once.** The gateway validates the caller's JWT.
  Backend credentials never leave the gateway: per-target `backendAuth`
  injects them.
- **Per-tool policy.** `mcpAuthorization` rules (CEL) hide and block tools by
  name.

Configuration is native agentgateway YAML in the `agentgateway_config` option
(use the raw YAML editor on the **Configuration** tab), used verbatim. The
config is checked against the project's JSON Schema:
<https://agentgateway.dev/schema/config>. Add
`# yaml-language-server: $schema=https://agentgateway.dev/schema/config` to
get editor validation when you edit it elsewhere.

On every start the add-on runs `agentgateway --validate-only` and refuses to
start on an invalid config, printing the gateway's own error.

---

## Options

### Option: `agentgateway_config`

The gateway's YAML configuration. Required: the add-on will not start with it
empty.

### Option: `extra_config_path`

An additional YAML file to merge in, **relative to `/config`** (your HA config
directory — mounted read-only), for example `agentgateway/extra.yaml`. A
leading `/config/` is also accepted. Leave empty to disable.

This is intended for a git-managed checkout:

```
/config/agentgateway/
    extra.yaml        # additional top-level keys, e.g. more binds/targets
```

agentgateway has no native way to load more than one config file, so the
add-on appends the extra file's contents after `agentgateway_config`'s own.
Because this is a textual append, not a real YAML merge, **the two files must
not define the same top-level key** (`binds`, `targets`, `policies`, ...) —
the add-on refuses to start and names the conflicting key if they do. This is
the same restriction already placed on the Cloudflare Access options below,
generalized to cover any top-level key.

The merged file is validated with `agentgateway --validate-only` on every
start, same as `agentgateway_config` alone.

### Option: `secrets`

A list of `{name, value}` entries. Each value is written to
`/data/secrets/<name>` (mode 0600, no trailing newline). Reference it from the
config with `file:` rather than pasting it inline, so the secret is not part of
the config text:

```yaml
backendAuth:
  key:
    file: /data/secrets/service_a_token
```

agentgateway watches file references, so a changed secret file is picked up
without a gateway restart; the add-on rewrites the files whenever it starts.
The gateway starts only after that init step has written its config, so a
change to `agentgateway_config`, `extra_config_path` or `secrets` takes effect
on a single add-on restart.
Names may contain letters, digits, `_`, `.` and `-`.

### Options: `cloudflare_access_team_hostname` and `cloudflare_access_aud`

Set both to require a valid Cloudflare Access JWT on every route. See
[Cloudflare Tunnel and Access](#cloudflare-tunnel-and-access). Leave both empty
to configure authentication yourself, or to run without it on a trusted network.

---

## Example

```yaml
# yaml-language-server: $schema=https://agentgateway.dev/schema/config
binds:
- port: 3000
  listeners:
  - routes:
    # A single backend.
    - name: service-a
      matches:
      - path:
          exact: /service-a/mcp
      backends:
      - mcp:
          targets:
          - name: service-a
            mcp:
              host: service-a.example.internal
              port: 8080
              path: /mcp
            policies:
              backendAuth:
                key:
                  file: /data/secrets/service_a_token

    # Several devices federated into one endpoint. Their tools appear as
    # device-1_<tool> and device-2_<tool>, and one tool is blocked.
    - name: devices
      matches:
      - path:
          exact: /devices/mcp
      policies:
        mcpAuthorization:
          # Rules ALLOW on match, so a deny is written as a negation.
          rules:
          - '!(mcp.tool.name in ["dangerous_tool"])'
      backends:
      - mcp:
          prefixMode: always
          targets:
          - name: device-1
            mcp:
              host: device-1.example.internal
              port: 80
              path: /api/mcp
            policies:
              backendAuth:
                key:
                  file: /data/secrets/device_1_token
          - name: device-2
            mcp:
              host: device-2.example.internal
              port: 80
              path: /api/mcp
            policies:
              backendAuth:
                key:
                  file: /data/secrets/device_2_token
```

With `secrets` set to:

```yaml
secrets:
  - name: service_a_token
    value: "..."
  - name: device_1_token
    value: "..."
  - name: device_2_token
    value: "..."
```

A backend that is another Home Assistant add-on is reached on its add-on
hostname (shown on that add-on's **Info** page, `xxxxxxxx-<slug>`) and the port
it listens on.

### Notes

- **Deny rules take bare tool names**, even when the tool list shows prefixed
  names (`device-1_dangerous_tool` is matched by `"dangerous_tool"`). Rules are
  allow-rules: a request is allowed if any rule matches, so write a deny as a
  negation as above. A blocked tool is hidden from the tool list, and a direct
  call to it fails with `unknown resource`.
- **Give each backend the least-privileged credential it needs.** The gateway
  limits which tools a caller can reach, but a narrow credential means the
  gateway is not the only line of defence.
- A backend that speaks only stateless POST JSON-RPC (no SSE, no sessions) works
  behind the gateway: the gateway provides sessions to its clients and talks to
  the backend statelessly.

---

## Cloudflare Tunnel and Access

This add-on does **not** run a `cloudflared` client itself. Tunnel connectivity
is managed by a separate `cloudflared` add-on; the options here only make the
gateway validate the Access token that arrives through it.

1. **Add an identity provider**: Zero Trust dashboard → **Settings →
   Authentication**.
2. **Create a self-hosted Access application** for the hostname you will serve
   the gateway on: **Access controls → Applications → Create new application →
   "Self-hosted and private"**.
3. **Add an Allow policy** (for example **Emails** = your address) so only you
   pass.
4. **If an MCP client needs to sign in itself** (for example a web chat's
   "add custom connector" flow), enable **managed OAuth** in the application's
   Advanced settings, with dynamic client registration and that client's
   redirect URI. Access then acts as the OAuth authorization server, and the
   gateway never sees the login. Check Cloudflare's current documentation for
   the exact options.
5. **Set the options** in this add-on:
   - `cloudflare_access_team_hostname`: the full hostname, not just your team
     name: `your-team.cloudflareaccess.com`.
   - `cloudflare_access_aud`: the Application Audience (AUD) tag on the Access
     application's **Overview** tab.
6. **Point the tunnel's public hostname** at this add-on, in the `cloudflared`
   add-on or the Cloudflare dashboard. Use the add-on's own hostname and the
   port your config binds, for example `http://xxxxxxxx-agentgateway:3000`
   (the add-on hostname is on this add-on's **Info** page). The port does not
   need to be published, which keeps the gateway unreachable from your LAN, so
   nothing can bypass Access. Optionally also enable **"Protect with Access"**
   on the tunnel's public hostname and paste in the same AUD tag, so
   `cloudflared` checks the token before proxying.
7. **Check it**: from outside Access, a request must be refused:

   ```bash
   curl -i https://your-hostname/service-a/mcp
   ```

With both options set, the add-on adds a gateway-wide `jwtAuth` policy that
reads the `Cf-Access-Jwt-Assertion` header Access sets on every request it has
authenticated, and checks its signature against the team's published keys, its
issuer, and its audience. Because the policy is gateway-wide it covers every
route, including ones added later. The keys are fetched when the add-on starts,
so a mistyped team hostname fails immediately with the fetch error.

The validated token is **passed on to the backends** (`preserveToken: true`).
agentgateway otherwise strips a validated JWT from the request, and a backend
that does its own Cloudflare Access check on `Cf-Access-Jwt-Assertion` (for
example the Obsidian add-on in Cloudflare Access mode) would answer every
request with 401. Requests without a valid token are still rejected at the
gateway. If a backend should not receive the Access JWT, drop the
`cloudflare_access_*` options and configure `jwtAuth` yourself with
`preserveToken: false` (the agentgateway default) on the routes you choose.

**Restrictions.** The generated policy targets the gateway named
`default/default`, which is what a `binds:` or `mcp:` config produces. A policy
aimed at a gateway that doesn't exist still passes validation and would leave
every route open, so the add-on refuses to start if `agentgateway_config`
defines top-level `gateways:` or `policies:` while these options are set. In
that case leave the options empty and configure `jwtAuth` yourself.

## Without Cloudflare

Without the Cloudflare options **the gateway serves every tool to anyone who can
reach the port**, and the add-on logs a warning at start. Keep the port
unpublished, or put `jwtAuth` / `mcpAuthentication` on every route yourself. See
the agentgateway [documentation](https://agentgateway.dev/docs/standalone/latest/)
and its `examples/mcp-authentication`.

## Networking

- The add-on listens on whatever port your config binds. `3000/tcp` is declared
  in the add-on but unpublished by default; publish it in the add-on's
  **Network** settings only if something outside Home Assistant's network needs
  to reach it directly, and add any other port you bind.
- There is no Home Assistant ingress panel: MCP clients authenticate with
  OAuth, which doesn't work through ingress.
- The add-on sets `IPV6_ENABLED=false`. Home Assistant's container network
  usually has no IPv6, and agentgateway otherwise fails to start with
  `Address family not supported by protocol`.

## Session key

agentgateway signs MCP session IDs with a key. If none is set it writes a
generated key into the config file. This add-on instead generates one at
`/data/agentgateway/session.key` and passes it as `SESSION_KEY`, so your
`agentgateway_config` is never modified by the gateway.
