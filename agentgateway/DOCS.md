# Home Assistant Add-on: agentgateway

## Overview

[agentgateway](https://agentgateway.dev) is a Rust gateway for MCP and A2A
traffic. This add-on runs it so that several MCP servers can sit behind one
hostname:

- **One endpoint, many backends.** Each backend gets its own path, for example
  `/jetkvm/mcp`, `/omnifocus/mcp`. A path can also federate several servers
  (for example three JetKVMs) into one tool list, with tool names prefixed by
  the target name (`ctrl-1_screenshot`).
- **Callers authenticate once.** The gateway validates the caller's JWT. Backend
  credentials never leave the gateway: per-target `backendAuth` injects them.
- **Per-tool policy.** `mcpAuthorization` rules (CEL) hide and block tools by
  name, for example the JetKVM `shell` tool.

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

### Option: `secrets`

A list of `{name, value}` entries. Each value is written to
`/data/secrets/<name>` (mode 0600, no trailing newline). Reference it from the
config with `file:` rather than pasting it inline, so the secret is not part of
the config text:

```yaml
backendAuth:
  key:
    file: /data/secrets/jetkvm_ctrl_1
```

agentgateway watches file references, so rotating a secret and restarting the
add-on is enough. Names may contain letters, digits, `_`, `.` and `-`.

---

## Example: JetKVM, OmniFocus and Obsidian behind one hostname

```yaml
# yaml-language-server: $schema=https://agentgateway.dev/schema/config
binds:
- port: 3000
  listeners:
  - routes:
    # Three JetKVMs as one endpoint. Tools appear as ctrl-1_screenshot, ...
    - name: jetkvm
      matches:
      - path:
          exact: /jetkvm/mcp
      policies:
        # <your OAuth/JWT validation here, see "Authentication">
        mcpAuthorization:
          # Rules ALLOW on match. This allows everything except these tools.
          rules:
          - '!(mcp.tool.name in ["shell", "call_method", "list_methods"])'
      backends:
      - mcp:
          prefixMode: always
          targets:
          - name: ctrl-1
            mcp:
              host: jetkvm-homelab-ctrl-1.int.taku.ie
              port: 80
              path: /api/mcp
            policies:
              backendAuth:
                key:
                  file: /data/secrets/jetkvm_ctrl_1
          - name: ctrl-2
            mcp:
              host: jetkvm-homelab-ctrl-2.int.taku.ie
              port: 80
              path: /api/mcp
            policies:
              backendAuth:
                key:
                  file: /data/secrets/jetkvm_ctrl_2
```

With `secrets` set to:

```yaml
secrets:
  - name: jetkvm_ctrl_1
    value: jk_...
  - name: jetkvm_ctrl_2
    value: jk_...
```

Backends that are other add-ons (OmniFocus, Obsidian) are reached on their
add-on hostname (see each add-on's **Info** page, `xxxxxxxx-<slug>`) and port
(`8642` for OmniFocus Sync MCP).

### Notes

- **Use `control`-role JetKVM API tokens, not `admin`.** The `shell` tool is a
  root shell on the JetKVM and `call_method` can reach anything the device
  API can. The deny rule above hides them from the tool list and rejects direct
  calls (the caller sees `unknown resource`), but a least-privilege token means
  the gateway is not the only line of defence.
- **Deny rules take bare tool names**, even when the tool list shows prefixed
  names (`ctrl-1_shell` is matched by `"shell"`). Rules are allow-rules: a
  request is allowed if any rule matches, so write the deny as a negation as
  above.
- JetKVM's native `/api/mcp` endpoint is a stateless POST-only JSON-RPC
  endpoint (no SSE, no sessions). The gateway provides sessions to its clients
  and talks to the device statelessly.

## Authentication

Not configured by default: **without a JWT policy the gateway serves every tool
to anyone who can reach the port.** Either keep the port unexposed, or put
`jwtAuth` / `mcpAuthentication` on every route, validating the issuer and
audience your identity provider (for example Cloudflare Access) publishes.
See the agentgateway
[MCP authentication](https://agentgateway.dev/docs/standalone/latest/) docs and
`examples/mcp-authentication` in its repository.

## Networking

- The add-on listens on whatever port your config binds. `3000/tcp` is declared
  in the add-on; add other ports to the add-on's **Network** settings if you
  bind them.
- There is no Home Assistant ingress panel: MCP clients authenticate with
  OAuth, which doesn't work through ingress.
- The add-on sets `IPV6_ENABLED=false`. Home Assistant's container network
  usually has no IPv6, and agentgateway otherwise fails to start with
  `Address family not supported by protocol`.

## Session key

agentgateway signs MCP session IDs with a key. If none is set it writes a
generated key into the config file. This add-on instead generates one at
`/data/agentgateway/session.key` and passes it as `SESSION_KEY`, so your
`agentgateway_config` is never modified.
