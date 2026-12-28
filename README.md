# Conall's Home Assistant Add-ons

My personal collection of add-ons for [Home Assistant](https://www.home-assistant.io/).

## Installation

Add this repository to your Home Assistant add-on store:

[![Add repository](https://my.home-assistant.io/badges/supervisor_add_addon_repository.svg)](https://my.home-assistant.io/redirect/supervisor_add_addon_repository/?repository_url=https%3A%2F%2Fgithub.com%2Fconallob%2Fhassio-addons)

Or manually: **Settings** → **Add-ons** → **Add-on Store** → **⋮** → **Repositories** and add `https://github.com/conallob/hassio-addons`.

---

## Add-ons

### [agentgateway](https://github.com/conallob/hassio-addons/tree/master/agentgateway)

**Version**: 1.8.1

MCP gateway: federates several MCP servers behind one OAuth-protected endpoint, injecting per-backend credentials and enforcing per-tool policy

### Overview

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

### Options

#### Option: `agentgateway_config`

The gateway's YAML configuration. Required: the add-on will not start with it
empty.

#### Option: `extra_config_path`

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

#### Option: `secrets`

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

#### Options: `cloudflare_access_team_hostname` and `cloudflare_access_aud`

Set both to require a valid Cloudflare Access JWT on every route. See
[Cloudflare Tunnel and Access](#cloudflare-tunnel-and-access). Leave both empty
to configure authentication yourself, or to run without it on a trusted network.

---

### Example

```yaml
## yaml-language-server: $schema=https://agentgateway.dev/schema/config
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

#### Notes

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

### Cloudflare Tunnel and Access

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

### Without Cloudflare

Without the Cloudflare options **the gateway serves every tool to anyone who can
reach the port**, and the add-on logs a warning at start. Keep the port
unpublished, or put `jwtAuth` / `mcpAuthentication` on every route yourself. See
the agentgateway [documentation](https://agentgateway.dev/docs/standalone/latest/)
and its `examples/mcp-authentication`.

### Networking

- The add-on listens on whatever port your config binds. `3000/tcp` is declared
  in the add-on but unpublished by default; publish it in the add-on's
  **Network** settings only if something outside Home Assistant's network needs
  to reach it directly, and add any other port you bind.
- There is no Home Assistant ingress panel: MCP clients authenticate with
  OAuth, which doesn't work through ingress.
- The add-on sets `IPV6_ENABLED=false`. Home Assistant's container network
  usually has no IPv6, and agentgateway otherwise fails to start with
  `Address family not supported by protocol`.

### Session key

agentgateway signs MCP session IDs with a key. If none is set it writes a
generated key into the config file. This add-on instead generates one at
`/data/agentgateway/session.key` and passes it as `SESSION_KEY`, so your
`agentgateway_config` is never modified by the gateway.

---
### [Grafana Alloy](https://github.com/conallob/hassio-addons/tree/master/alloy)

**Version**: 1.23.0

Grafana Alloy observability collector — scrape Home Assistant Prometheus metrics and/or forward logs to Loki

[Grafana Alloy](https://grafana.com/oss/alloy-opentelemetry-collector/) is an
OpenTelemetry-compatible observability collector. This add-on can:

- **Scrape Home Assistant Prometheus metrics** and remote-write them to Grafana
  Cloud, Mimir, Prometheus, or any compatible endpoint.
- **Forward Home Assistant logs** to Loki or any Loki-compatible endpoint.
- Run **both simultaneously**, or accept a **fully custom Alloy River config**
  for advanced pipelines.

### Installation

1. Add `https://github.com/conallob/hassio-addons` to your add-on store.
2. Install **Grafana Alloy**.
3. Configure the options below and start the add-on.

### Configuration

#### Scrape Home Assistant Prometheus metrics

```yaml
collect_prometheus: true
prometheus_scrape_interval: "60s"
remote_write_url: "https://prometheus-prod-xx.grafana.net/api/prom/push"
remote_write_username: "<Grafana Cloud user ID>"
remote_write_password: "<Grafana Cloud API key>"
```

Home Assistant exposes a Prometheus endpoint at `/api/prometheus` (requires the
[Prometheus integration](https://www.home-assistant.io/integrations/prometheus/)
to be enabled). The add-on scrapes it through the Supervisor proxy
(`http://supervisor/core/api/prometheus`), authenticating with its Supervisor
token; `homeassistant_api: true` in `config.yaml` is what permits that. Without
it the Supervisor logs `Not permitted API access` and the scrape target is down.
No manual token configuration is needed.

#### Forward Home Assistant logs to Loki

```yaml
collect_logs: true
loki_url: "https://logs-prod-xx.grafana.net/loki/api/v1/push"
```

#### Both at once

```yaml
collect_prometheus: true
collect_logs: true
remote_write_url: "https://prometheus-prod-xx.grafana.net/api/prom/push"
remote_write_username: "<user>"
remote_write_password: "<key>"
loki_url: "https://logs-prod-xx.grafana.net/loki/api/v1/push"
```

#### Custom Alloy River config

Set `alloy_config` to a full [Alloy River](https://grafana.com/docs/alloy/)
configuration string. When set, all other collection options are ignored.

#### Extra git-managed config file

Set `extra_config_path` to a `.alloy` file, or a directory of `.alloy` files,
**relative to `/config`** (your HA config directory), for example
`alloy/extra.alloy`. A leading `/config/` is also accepted.

```
/config/alloy/
    extra.alloy        # additional components, e.g. another prometheus.scrape
```

Alloy natively loads every `*.alloy` file in a directory as one combined
config, so the add-on stages its own generated (or `alloy_config`) file
alongside the extra file(s) in `/etc/alloy/config.d/` and runs `alloy run` on
that directory — no custom merge step, but component names must be unique
across all the staged files (Alloy itself refuses to start otherwise). The
add-on refuses to start if `extra_config_path` matches no `.alloy` files or
points outside `/config`.

#### Components above general availability

Alloy refuses to load a component that is below its stability level, so a config using, for example, `otelcol.auth.google` (public-preview) needs `stability_level: public-preview`. The add-on log prints the level in force.

#### Google Cloud credentials

Set `google_credentials_path` to a credentials file under `/config` (for example `alloy/gcp/credentials.json`, kept out of git) and Google Application Default Credentials find it: `otelcol.auth.google` and the other Google components need no extra setting. The add-on refuses to start if the path is outside `/config` or the file is missing, and never prints the file's contents. With only `extra_config_path` set, `collect_prometheus` and `collect_logs` can both be `false`; Alloy then runs just your files.

### Options

| Option | Default | Description |
|--------|---------|-------------|
| `log_level` | `info` | Alloy log verbosity |
| `collect_prometheus` | `true` | Scrape HA Prometheus endpoint |
| `collect_logs` | `false` | Tail HA log and forward to Loki |
| `prometheus_scrape_interval` | `60s` | How often to scrape metrics |
| `remote_write_url` | `""` | Prometheus remote_write endpoint |
| `remote_write_username` | `""` | HTTP Basic auth username |
| `remote_write_password` | `""` | HTTP Basic auth password |
| `loki_url` | `""` | Loki push endpoint |
| `alloy_config` | `""` | Fully custom Alloy River config (overrides all above) |
| `extra_config_path` | `""` | Extra `.alloy` file/directory to merge in, relative to `/config` |
| `stability_level` | `generally-available` | Alloy's `--stability.level`: `generally-available`, `public-preview` or `experimental` |
| `google_credentials_path` | `""` | Google credentials file (service account key or `external_account`), relative to `/config`; exported as `GOOGLE_APPLICATION_CREDENTIALS` |

### Ports

| Port | Purpose |
|------|---------|
| 12345 | Alloy HTTP UI and API |

### Prerequisites

- For Prometheus metrics: enable the [Prometheus integration](https://www.home-assistant.io/integrations/prometheus/) in Home Assistant.
- For log forwarding: a running Loki instance (local or Grafana Cloud).

### More information

- [Grafana Alloy documentation](https://grafana.com/docs/alloy/)
- [Alloy River config reference](https://grafana.com/docs/alloy/latest/reference/)

---
### [Calibre-Web Automated](https://github.com/conallob/hassio-addons/tree/master/calibre-web-automated)

**Version**: 4.0.8

Automated Calibre-Web ebook library manager with ingest-folder monitoring, format conversion and metadata enforcement

### Overview

Calibre-Web Automated (CWA) manages a Calibre library through a web UI and
automates the boring parts: drop a book into a watched ingest folder and it
gets converted, added to the library, checked for a cover, and (optionally)
converted to Kepub for Kobo sync — no manual `calibredb` or Calibre-Web admin
steps required.

The add-on's version tracks the upstream [Calibre-Web Automated release](https://github.com/crocodilestick/Calibre-Web-Automated/releases)
it bundles one-to-one — check `config.yaml`'s `version` (or `build.yaml`'s
`CWA_VERSION` for the exact git tag fetched at build time) to see which CWA
release is currently packaged.

This add-on runs the upstream CWA application, the real Calibre binaries and
kepubify unmodified; only the surrounding container (base image, init
scripts, volume layout) is adapted for Home Assistant's Supervisor and
s6-overlay conventions.

On first start, CWA creates its own SQLite databases (`app.db`, `cwa.db`) and
prompts you to create an admin account the first time you open the web UI —
there's no add-on option for that.

---

### Options

#### Option: `library_dir`

Path, relative to `/share`, where the Calibre library lives. Created
automatically if it doesn't exist. Point this at an existing library to
import it as-is.

Default: `calibre-web-automated/library`

#### Option: `ingest_dir`

Path, relative to `/share`, that CWA watches for new ebooks to
automatically import. Drop a supported file (EPUB, MOBI, AZW3, PDF, CBZ/CBR,
and others) in here via Samba/the File editor add-on and CWA picks it up
within seconds.

Default: `calibre-web-automated/ingest`

#### Option: `network_share_mode`

Set this to `true` if `/share` is itself a network mount (NFS/SMB) on your
Home Assistant host. `inotify`-based file watching is unreliable over
network filesystems, so this switches the ingest watcher and metadata change
detector to a polling fallback instead, and skips `chown`-ing files it
doesn't need to touch on the mount.

Default: `false`

---

### Volumes

CWA's own app state (`app.db`, `cwa.db`, conversion temp files, etc.) lives
under the add-on's private, persistent `/data` volume — not under `/share`
or Home Assistant's own `/config` — since it's internal application state,
not something to browse or edit directly. The library and ingest folders
above are the two paths you're expected to interact with, both under
`/share` so they're reachable from other add-ons (e.g. Samba) too.

| Container path | Backed by |
|---|---|
| `/config` (CWA's own, not HA's) | `/data/config` |
| `/calibre-library` | `/share/<library_dir>` |
| `/cwa-book-ingest` | `/share/<ingest_dir>` |

### Ports

| Port | Purpose |
|------|---------|
| 8083 | Calibre-Web Automated web UI (also mappable directly) |
| 8084 | Ingress-only reverse proxy in front of 8083 (internal; not mapped) |

### Known limitations

- **RAR/CBR extraction**: full RAR5 support requires the proprietary `unrar`
  binary, which isn't packaged for Debian. The build falls back to
  `unrar-free` (RAR3-era support only) when available; older or RAR5-format
  `.cbr`/`.rar` files may fail to extract.
- **Kernel/Qt6 compatibility**: CWA's own `cwa-init` service checks the host
  kernel version and strips Qt6 ABI tags on very old kernels (pre-6.0) to
  keep PDF/WebEngine features working; this is unchanged from upstream.
- This add-on has not yet been build- or run-tested against a live
  Supervisor install — see the README for details.

### Upstream documentation

- [Calibre-Web Automated wiki](https://github.com/crocodilestick/Calibre-Web-Automated/wiki)
- [Calibre-Web Automated README](https://github.com/crocodilestick/Calibre-Web-Automated#readme)

---
### [Cloudprober](https://github.com/conallob/hassio-addons/tree/master/cloudprober)

**Version**: 0.14.7

Synthetic probing for Home Assistant and your network, with git-manageable extra config

### Overview

[Cloudprober](https://cloudprober.org) runs synthetic probes (HTTP, ping, DNS,
TCP, external scripts and more) and exposes the results as Prometheus metrics.
The status page is available from the Home Assistant sidebar (ingress), and
metrics are served at `/metrics` on port 9313.

Configuration is native Cloudprober config (textproto), documented at
[cloudprober.org/docs/config](https://cloudprober.org/docs/config/overview/).
The add-on ships with a working default (one HTTP probe of Home Assistant plus a
Prometheus surfacer) so it runs out of the box.

---

### Options

#### Option: `cloudprober_config`

The main Cloudprober config, in textproto format, used verbatim. Edit it in the
add-on's raw YAML editor as a multi-line string.

#### Option: `extra_config_path`

An additional config file (or glob) to include, **relative to
`/homeassistant`** (your HA config directory), for example
`cloudprober/extra.cfg` or `cloudprober/*.cfg`. A leading `/homeassistant/` is
also accepted. Leave empty to disable.

This is intended for a git-managed checkout:

```
/homeassistant/cloudprober/
    probes.cfg        # probe { ... } blocks
```

With `extra_config_path: "cloudprober/probes.cfg"` the add-on appends
`include "<relative path>"` to the generated main config, so Cloudprober loads
the file as if its contents were written inline.

Things to know:

- The file must be **textproto** (`.cfg`), the same format as
  `cloudprober_config`. The include is textual, so YAML or JSON files cannot be
  included.
- Repeated blocks such as `probe { ... }` and `surfacer { ... }` merge from both
  sources, but probe names must be unique across them. The default
  `cloudprober_config` already declares a `PROMETHEUS` surfacer, so don't add
  another in the extra file.
- The add-on refuses to start if `extra_config_path` matches no files or points
  outside `/homeassistant`, naming the path in the log.
- The `/homeassistant` mount is read-only.
- The generated config, including the extra file, is validated with
  `cloudprober -configtest` on every start; the add-on refuses to start and logs
  Cloudprober's error if it fails. Home Assistant has no on-save hook for
  add-ons, so saving options alone doesn't trigger this: restart to apply and
  validate.
- Cloudprober reads its config at start-up. After a `git pull`, **restart the
  add-on** to pick up changes.

To validate the file in CI on the git repo itself, the same check works
standalone (the extra file must be valid on its own):

```bash
cloudprober --config_file cloudprober/probes.cfg -configtest
```

At least one of `cloudprober_config` and `extra_config_path` must be non-empty.

#### Option: `grpc_enabled`

Start Cloudprober's **default gRPC server** (its own API) on port 9314 (default:
off). Cloudprober has no built-in port for this, so the add-on sets
`CLOUDPROBER_GRPC_PORT=9314` when it is on. A `grpc_port` set in your own config
takes precedence over this option; the add-on logs a notice, and a warning if it
isn't 9314, since that port can't then be published from the add-on's Network
settings. This is separate from the built-in `GRPC` server below, which is
enabled by config alone.

#### Option: `env_vars`

A list of environment variables to set for Cloudprober, as `name`/`value`
pairs. Use it for anything Cloudprober reads from the environment, for example
global metric labels:

```yaml
env_vars:
  - name: CLOUDPROBER_ADDITIONAL_LABELS
    value: "site=home,env=prod"
```

`CLOUDPROBER_ADDITIONAL_LABELS` takes comma-separated `key=value` pairs that are
added to every metric (existing probe labels win). See
[Additional labels](https://cloudprober.org/docs/how-to/additional-labels/).

Variables are also available to your config: Cloudprober replaces `**$NAME**` in
the config text with the variable's value, which keeps site-specific values out
of a shared, git-managed config file.

Things to know:

- Names must be valid shell identifiers. Names the add-on manages
  (`CLOUDPROBER_PORT`, `SUPERVISOR_TOKEN`, `HASSIO_TOKEN`, `PATH`,
  `LD_PRELOAD`, `LD_LIBRARY_PATH`, anything starting `S6_`) are rejected and the
  add-on refuses to start.
- `CLOUDPROBER_GRPC_PORT` is set by `grpc_enabled`; if both are used,
  `grpc_enabled` wins.
- Values are stored in the add-on's options and are visible to anyone who can
  view its configuration, so don't treat this as secret storage. Startup logs
  list variable names, never values.
- Variables apply at start-up; restart the add-on after changing them.

#### Option: `log_level`

Verbosity of the add-on's own startup logging.

---

### Example

`cloudprober_config`:

```
surfacer {
  type: PROMETHEUS
}
```

`extra_config_path`: `cloudprober/probes.cfg`

`/homeassistant/cloudprober/probes.cfg`:

```
probe {
  name: "router"
  type: PING
  targets {
    host_names: "192.168.1.1"
  }
  interval_msec: 10000
  timeout_msec: 2000
}
```

### Built-in servers

Cloudprober can also run [built-in servers](https://cloudprober.org/docs/how-to/built-in-servers/)
that act as probe targets, for example for a second Cloudprober instance to
probe. They are enabled by adding `server { ... }` blocks to
`cloudprober_config` or your extra config file:

```
server {
  type: HTTP
  http_server {
    port: 3141
  }
}
```

The servers bind inside the add-on regardless, so other add-ons and Home
Assistant can reach them on the internal network. To reach one from elsewhere
on your network, set a host port for it in the add-on's **Network** settings.
Home Assistant can only publish ports the add-on declares, so use the default
ports below.

| Server | Block | Default port |
|--------|-------|--------------|
| HTTP (`/healthcheck`, `/lameduck`, data handlers) | `type: HTTP` | 3141/tcp |
| gRPC (probe target) | `type: GRPC` | 3142/tcp |
| UDP (echo/discard) | `type: UDP` | none — `port` is required; UDP ports are **not** declared, so these are reachable only from inside Home Assistant's network |

### Ports

| Port | Purpose |
|------|---------|
| 9313/tcp | Status page and Prometheus metrics (`/metrics`). Used by the ingress panel; unmapped to the host by default. |
| 9314/tcp | Default gRPC server (API), only when `grpc_enabled` is true; unmapped to the host by default. |
| 3141/tcp | Built-in HTTP server, only if configured with `server { type: HTTP }`; unmapped by default. |
| 3142/tcp | Built-in gRPC server, only if configured with `server { type: GRPC }`; unmapped by default. |

Probes that use ICMP or raw sockets may need extra privileges that this add-on
does not request; HTTP, TCP and DNS probes work without them.

---
### [MyFitnessPal MCP](https://github.com/conallob/hassio-addons/tree/master/myfitnesspal-mcp)

**Version**: 1.4.0

Model Context Protocol server for MyFitnessPal (food diary, foods, exercises, measurements, goals, water) over streamable HTTP

### Overview

This add-on runs [`myfitness-mcp`](https://github.com/delize/myfitness-mcp)
— a [Model Context Protocol](https://modelcontextprotocol.io/) server for
MyFitnessPal — using its native **streamable HTTP** transport, so Claude (as
a custom remote connector) or any other MCP client can read and write your
MyFitnessPal data:

| Area | Tools |
|------|-------|
| Food diary | `mfp_get_diary`, `mfp_add_food_to_diary`, `mfp_update_food_entry`, `mfp_delete_food_entry` |
| Foods | `mfp_search_food`, `mfp_get_food_details`, `mfp_get_recent_foods`, `mfp_get_frequent_foods`, `mfp_get_my_foods`, `mfp_create_food` |
| Body measurements | `mfp_get_measurements`, `mfp_set_measurement` |
| Exercise | `mfp_get_exercises` |
| Goals | `mfp_get_goals`, `mfp_set_goals` |
| Water | `mfp_get_water`, `mfp_set_water` |
| Reports | `mfp_get_report` |

See the [upstream README](https://github.com/delize/myfitness-mcp#tools) for
details of each tool.

**Endpoint**: `http://<home-assistant-host>:<port>/mcp`, where `<port>` is
whatever you map container port `8000` to in this add-on's **Network**
settings. The port is **not mapped by default** — set one before starting
the add-on, unless you only reach it through a reverse-proxy add-on (e.g.
Cloudflared, NGINX Proxy Manager) over Home Assistant's internal network.

There is no ingress panel: this add-on has no web UI of its own, and MCP
clients can't authenticate through Home Assistant's ingress proxy anyway.

---

### Step 1: Give the add-on your MyFitnessPal session cookies

MyFitnessPal's login page is captcha-protected, so this add-on **never asks
for your MyFitnessPal password**. Instead it reads session cookies from a
browser that is already logged in. Configure exactly one of the following
(if both a Firefox profile and a cookies file are set, the Firefox profile
wins and the cookies file is only a fallback).

Session cookies last roughly 30 days. When tools start failing with
authentication errors, log into MyFitnessPal again and refresh the cookies.

#### Option A: `firefox_profile_dir` (recommended)

1. Log into [myfitnesspal.com](https://www.myfitnesspal.com) in Firefox.
2. Copy that Firefox profile's `cookies.sqlite` (and `cookies.sqlite-wal`
   if present) into a directory under `/share`, e.g. via the Samba add-on
   into `/share/myfitnesspal/firefox-profile/`. Find the profile directory
   from Firefox's `about:profiles` page. Copying the whole profile directory
   also works.
3. Set `firefox_profile_dir: /share/myfitnesspal/firefox-profile`.

The directory itself, or any directory one level below it, must contain a
`cookies.sqlite`. The file is re-read automatically whenever it changes, so
refreshing an expired session is just a matter of copying a new
`cookies.sqlite` over the old one — no add-on restart needed.

#### Option B: `cookies_file`

Path to a JSON file holding the cookies, in either of these formats:

```json
{"cookies": {"cookie_name": "cookie_value", "...": "..."}}
```

```json
{"cookie_name": "cookie_value", "...": "..."}
```

Export every cookie for `myfitnesspal.com` from a logged-in browser (e.g.
the browser's developer tools, **Application/Storage → Cookies**), and save
the file either under `/share` (e.g. `/share/myfitnesspal/cookies.json`) or
in this add-on's own config folder, which appears inside the add-on as
`/config` (e.g. `cookies_file: /config/cookies.json`; on the host/Samba
share it's `addon_configs/<id>_myfitnesspal-mcp/cookies.json`). Like the
Firefox profile, the file is re-read automatically whenever it changes.

#### Option C: `cookies_json`

The same JSON as Option B, pasted directly into this option instead of
saved to a file. Convenient, but refreshing expired cookies means editing
the add-on configuration (which restarts it). Can't be combined with
`cookies_file`.

---

### Step 2: Choose how MCP clients authenticate

#### Option: `oauth_passcode` / `resource_url`

Set **both** to enable OAuth 2.1 (with dynamic client registration and
PKCE), which is what Claude's custom remote connectors require:

- `oauth_passcode`: a long random secret, e.g. the output of
  `python3 -c 'import secrets; print(secrets.token_urlsafe(32))'`.
- `resource_url`: the exact public URL clients use to reach this add-on,
  scheme and host only, no path — e.g. `https://mfp.example.com`.

Then, in Claude, add a custom connector with URL
`https://mfp.example.com/mcp`, leaving the OAuth client ID/secret blank.
Claude redirects you to the add-on's passcode page once; enter
`oauth_passcode` there.

Leave **both** empty to run **unauthenticated** — only do that if port 8000
is reachable from a trusted network alone. Setting just one of them is
treated as a misconfiguration and the add-on refuses to start.

The passcode proves "the caller knows the passcode", not identity — keep
network-level access control in front of any internet-facing deployment.

Issued OAuth tokens are held in memory only, so **restarting the add-on (or
Home Assistant) means re-entering the passcode** in each connected client.

#### Option: `access_token_ttl`

Access token lifetime in seconds. When a token expires the client
re-authorizes, which may mean re-entering the passcode.

Default: `2592000` (30 days)

#### Option: `allowed_hosts`

Comma-separated `Host` header values the server will accept, e.g.
`mfp.example.com,mfp.example.com:443` when behind a reverse proxy. Setting
this enables DNS-rebinding protection, and then **only** those hosts (plus
`localhost`) are accepted — so direct LAN access via
`http://<home-assistant-ip>:<port>` stops working unless you list that too.

Default: `""` (protection disabled; any `Host` is accepted)

---

### Exposing it to Claude

Claude's remote connectors need an HTTPS URL reachable from the internet.
The usual Home Assistant approaches work, for example:

- The **Cloudflared** add-on, with a public hostname pointing at this
  add-on's port 8000.
- The **NGINX Home Assistant SSL proxy** / **NGINX Proxy Manager** add-on,
  with a host forwarding to this add-on's port.

Whatever you use, set `resource_url` to the resulting public URL and
`allowed_hosts` to its host name.

---

### Known issues

- Not verified end to end on a live Supervisor install: the upstream server
  was smoke-tested on Python 3.11 (Debian bookworm's version, used by this
  add-on) with the same environment this add-on sets, but the container
  image itself has not been built and run under Supervisor yet.
- Session cookies expire (~30 days) and must be refreshed by hand, as
  described above.
- OAuth tokens don't survive an add-on restart (see above).

---
### [ntfy](https://github.com/conallob/hassio-addons/tree/master/ntfy)

**Version**: 2.37.2

Self-hosted push notification server with optional SSL support via the HA Let's Encrypt add-on

Self-hosted push notification server ([ntfy.sh](https://ntfy.sh)) with Home Assistant ingress support and optional HTTPS via the HA Let's Encrypt add-on.

### Features

- **Home Assistant Ingress**: Access the ntfy web UI directly from the Home Assistant sidebar
- **SSL support**: Use certificates issued by the [Home Assistant Let's Encrypt add-on](https://github.com/home-assistant/addons/tree/master/letsencrypt)
- **Persistent storage**: Message cache, user database, and attachments survive restarts
- **iOS push support**: Upstream relay to ntfy.sh for instant iOS notifications

### Installation

1. Add this repository to your Home Assistant add-on store
2. Install the **ntfy** add-on
3. Configure the add-on options (see below)
4. Start the add-on

### Configuration

#### Minimal (ingress only, no external access)

No configuration needed. Start the add-on and access ntfy through the Home Assistant sidebar.

#### With SSL (recommended for external access)

SSL certificates are managed by the [Home Assistant Let's Encrypt add-on](https://github.com/home-assistant/addons/tree/master/letsencrypt). The LE add-on issues the certificate and copies it to the shared `/ssl/` directory that ntfy reads from. Both add-ons must be configured with matching filenames.

**Step 1** — Configure the HA Let's Encrypt add-on to issue a cert for your ntfy domain and copy it to `/ssl/` with a unique filename:

```yaml
## HA Let's Encrypt add-on configuration
domains:
  - ntfy.example.com
certfile: ntfy.pem
keyfile: ntfy.key
```

**Step 2** — Configure ntfy to use those same filenames:

```yaml
## ntfy add-on configuration
domain: "ntfy.example.com"
ssl: true
certfile: "ntfy.pem"
keyfile: "ntfy.key"
auth_default_access: "deny-all"
```

**Step 3** — Run the HA Let's Encrypt add-on to issue/renew the certificate, then start ntfy.

Ensure port 443 is forwarded from your router to your Home Assistant host for external HTTPS access. The LE add-on handles renewal automatically; restart ntfy after each renewal to pick up the new certificate.

### Options

| Option | Default | Description |
|--------|---------|-------------|
| `domain` | `""` | Public domain name for external access |
| `ssl` | `false` | Enable HTTPS using certificates from `/ssl/` |
| `certfile` | `fullchain.pem` | SSL certificate filename (relative to `/ssl/`) |
| `keyfile` | `privkey.pem` | SSL private key filename (relative to `/ssl/`) |
| `auth_default_access` | `read-write` | Default access: `read-write`, `read-only`, `write-only`, `deny-all` |
| `upstream_base_url` | `https://ntfy.sh` | Upstream server for iOS push notifications |
| `log_level` | `info` | Log verbosity: `trace`, `debug`, `info`, `warn`, `error` |
| `extra_config_path` | `""` | Extra `server.yml` settings to merge in, relative to `/config` |

#### Extra git-managed config file

Set `extra_config_path` to a YAML file, **relative to `/config`** (your HA
config directory), for example `ntfy/extra.yml`. A leading `/config/` is also
accepted.

```
/config/ntfy/
    extra.yml        # e.g. visitor-request-limit-burst, enable-signup, ...
```

ntfy's `server.yml` has no native include, so the add-on appends this file's
contents after its own generated settings. It must not set a key the add-on
already manages (`base-url`, `listen-http`, `listen-https`, `cert-file`,
`key-file`, `behind-proxy`, `cache-file`, `cache-duration`, `auth-file`,
`attachment-cache-dir`, `auth-default-access`, `upstream-base-url`,
`log-level`, `log-format`, `keepalive-interval`) — the add-on refuses to
start and names the conflicting key if it does. Use it for any other
[ntfy server option](https://docs.ntfy.sh/config/) the add-on doesn't expose.

### Ports

| Port | Purpose |
|------|---------|
| 443 | ntfy HTTPS API (optional, requires `ssl: true`) |

### Usage

#### Send a notification

```bash
curl -d "Hello from Home Assistant" https://ntfy.example.com/my-topic
```

#### Subscribe in the ntfy app

Point the ntfy Android/iOS app at `https://ntfy.example.com` and subscribe to your topics.

#### Home Assistant automations

Use the [REST command](https://www.home-assistant.io/integrations/rest_command/) integration:

```yaml
rest_command:
  ntfy_notify:
    url: "https://ntfy.example.com/my-topic"
    method: POST
    content_type: "application/json"
    payload: '{"message": "{{ message }}", "title": "{{ title }}"}'
```

### More information

- [ntfy documentation](https://docs.ntfy.sh/)
- [ntfy GitHub](https://github.com/binwiederhier/ntfy)
- [Home Assistant Let's Encrypt add-on](https://github.com/home-assistant/addons/tree/master/letsencrypt)

---
### [Obsidian Headless](https://github.com/conallob/hassio-obsidian-headless)

**Version**: 0.0.26  **Image**: external (`ghcr.io/conallob/hassio-obsidian-headless`)

Syncs your Obsidian vault via Obsidian Sync (headless daemon). Optionally exposes the vault as a remote MCP server with bearer-token or OAuth 2.1 authentication. Supports Tailscale and direct HTTPS access.

> The container image for this add-on is built and published by [https://github.com/conallob/hassio-obsidian-headless](https://github.com/conallob/hassio-obsidian-headless). Only the Home Assistant add-on metadata is hosted in this repository.

This add-on provides three services in a single container:

1. **Obsidian Sync daemon** (`obsidian-headless`) — keeps a local copy of your
   vault continuously synced via your Obsidian Sync subscription. No GUI required.

2. **Obsidian MCP server** (`obsidian-web-mcp`) — exposes your vault as a
   **remote, streamable HTTP** MCP server so AI assistants (e.g. Claude.ai) can
   read and search your notes from anywhere — not just from a desktop machine.

3. **reMarkable Cloud sync** (optional) — pulls documents from your reMarkable
   tablet into Obsidian automatically as Markdown notes with embedded PDFs.

---

### Why this add-on vs the alternatives?

| | This add-on | Obsidian Community Plugin MCP servers | mcpvault.org |
|---|---|---|---|
| Hosting | Self-hosted on your HA instance | Self-hosted, runs inside Obsidian desktop | Third-party cloud |
| Obsidian desktop required? | No — syncs headlessly 24/7 | Yes — Obsidian must be open | No |
| MCP transport | **Remote streamable HTTP** | Local stdio / localhost only | HTTP (cloud) |
| Works with Claude.ai web? | **Yes** | No — desktop-only clients only | Yes |
| Works with API/custom clients? | **Yes** | No | Yes |
| Data leaves your network? | No | No | Yes |
| Tunnel options | Local network, Tailscale, HTTPS | None | N/A |

**The key differentiator**: Community plugin MCP servers use the stdio or
localhost transport, which only works with desktop MCP clients (e.g. Claude
Desktop). This add-on serves the streamable HTTP transport over your network,
so any MCP client — including Claude.ai, custom API integrations, and remote
agents — can connect without Obsidian or a desktop machine running.

---

### Requirements

- An active **Obsidian Sync** subscription
- Your vault must already be set up in Obsidian Sync before configuring this add-on
- If your vault uses **end-to-end encryption**, you will need the vault encryption
  password (distinct from your Obsidian account password)

---

### Step 1: Get your Obsidian Auth Token

The auth token is **not** shown anywhere in the Obsidian desktop app UI. The add-on
includes a built-in token generator that handles this for you.

1. Install and **start** the add-on (no configuration needed yet)
2. Open **`http://<your-ha-ip>:8422/`** in your browser
3. Sign in with your Obsidian account email and password (plus 2FA if enabled)
4. The token is **saved automatically** — no copy/paste into config needed
5. Restart the add-on

> Your credentials are sent directly to `api.obsidian.md` — they are never
> stored or logged by the add-on. The resulting token is saved to
> `/data/obsidian.token` and picked up automatically on restart.

If you prefer to set the token explicitly, paste it into `obsidian_auth_token`
in the add-on configuration. A manually configured token takes priority over
the saved file.

**Alternative (if you have Node 22 installed locally):**
```bash
npx obsidian-headless get-token
```

---

### Step 2: Find your Vault Name

The vault name is case-sensitive and must match exactly what Obsidian Sync shows.
To list your remote vaults, run on a machine with Node 22:

```bash
OBSIDIAN_AUTH_TOKEN=<your-token> npx obsidian-headless sync-list-remote
```

Or check the Obsidian desktop app: **Settings → Sync → Remote vault**.

---

### Step 3: Configure the add-on

Minimum required fields:

| Field | Description |
|---|---|
| `vault_name` | Exact vault name from Step 2 |
| `obsidian_auth_token` | Optional — auto-saved by the port 8422 UI; set explicitly to override |
| `vault_password` | Only if your vault uses E2E encryption |

The vault will sync to `/share/obsidian-vault` on your HA host, accessible
from other add-ons and the HA file system.

---

### Optional: MCP Server

Set `enable_mcp: true` to expose your vault as a remote MCP server on port 8420.

#### MCP server runtime

The MCP server itself is [`obsidian-web-mcp`](https://github.com/jimprosser/obsidian-web-mcp),
a third-party **Python** project — this add-on packages and configures it, it is
not code we maintain. It was chosen because it already implements the MCP
protocol (streamable HTTP transport), vault search/indexing, frontmatter
parsing, and Bearer/OAuth 2.1 auth; writing an equivalent from scratch (e.g.
in Go, matching the rest of this add-on's own binaries) would mean
reimplementing all of that.

The trade-off is that the final container image needs a working Python 3.12
runtime. Since Debian bookworm's `apt` only ships Python 3.11, and
`obsidian-web-mcp` requires 3.12+, the Dockerfile copies a self-contained
Python 3.12 runtime out of a `python:3.12-slim-bookworm` builder stage rather
than relying on `apt`. If you see the MCP server crash-looping in the logs
with a `GLIBC_x` version error, it almost always means that runtime copy and
the final base image have drifted apart — see the `Dockerfile` comments
around the `mcp-builder` stage for the current pinning rationale.

If instead you see `ModuleNotFoundError: No module named 'mcp.server.fastmcp'`
(or similar), that's `obsidian-web-mcp`'s own `mcp` SDK dependency, not our
runtime — `obsidian-web-mcp`'s `pyproject.toml` declares an unbounded
`mcp[cli]>=1.9.0`, so an unpinned `pip install` will happily pull in a
breaking major release of the upstream MCP Python SDK. We pin `mcp[cli]`
to a known-compatible range explicitly in the `mcp-builder` Dockerfile
stage; if this recurs after an SDK major bump, that pin is what needs updating.

#### Network binding

The MCP server listens on `0.0.0.0:8420` inside the container (not `127.0.0.1`),
so it's reachable on your LAN via the published port 8420. What's actually
reachable from outside the container is still controlled by Docker's port
publishing (`ports` in `config.yaml`) and your `tunnel_mode` setting — binding
all interfaces here does not, by itself, expose anything beyond what you've
already opted into. Auth (bearer token and/or OAuth) is enforced regardless
of how the request arrives, except in the local-only, no-tunnel case
described below.

#### Authentication

There are only two auth options here, and **only one of them is backed by real
per-user identity** — native Cloudflare Access mode (below). Everything else is a
static shared secret, whatever shape it takes:

- **Bearer token** (`mcp_auth_token`): a long random secret. Generate one with:
  ```bash
  openssl rand -hex 32
  ```
  `obsidian-vault-mcp`'s own auth middleware unconditionally requires this to be set —
  it 500s on every request with `"Server misconfigured: no auth token set"` otherwise.
  It is required for every `tunnel_mode` except `none` (trusted local network) and
  native Cloudflare Access mode (see below).
- **OAuth login screen** (`oauth_login_username` / `oauth_login_password`): a **separate** thing
  from the bearer token above, not a stronger one — just a different shape of shared
  secret, needed only because some MCP clients require this specific flow. Notably,
  Claude.ai's "Add remote MCP server" UI does a full OAuth authorization-code flow: it
  dynamically registers itself (`/oauth/register`), then redirects to a login screen
  (`/oauth/authorize`) for a human to approve. That screen is gated by
  `oauth_login_username`/`oauth_login_password`, a **single
  shared credential pair** (default username: `obsidian`), not per-user/per-identity
  auth, and **not** connected to any real identity provider. Without `oauth_login_password`
  set, this login screen fails closed and such clients can never complete registration.
  This flow is only mounted at all when *not* using native Cloudflare Access mode —
  see the next paragraph. Treat `oauth_login_password` as a real secret
  (`openssl rand -hex 32`, not something memorable): a plain Cloudflare Access
  Application in front only challenges *browser* traffic before it reaches this
  screen — anyone who reaches the origin directly (LAN access, a tunnel
  misconfiguration, a route Access doesn't cover) hits this login form with nothing
  else in front of it.

> **Important: real Google/SSO login and this flow are mutually exclusive.** Native
> Cloudflare Access mode (`cloudflare_access_team_hostname` + `cloudflare_access_aud`, see below) is the
> only way to gate this server with your actual identity provider — but
> `obsidian-vault-mcp` deliberately does not mount its own `/oauth/*` routes in that
> mode (serving a second, competing, unauthenticated-by-Access login surface
> underneath a real SSO gate would defeat the point of it). That means **Claude.ai's
> connector UI cannot complete setup against a hostname in native Cloudflare Access
> mode** — it needs the `/oauth/register` and `/oauth/authorize` endpoints, which
> simply don't exist in that mode (404, surfaced by Claude.ai as "Couldn't register
> with ... sign-in service"). If you need Claude.ai's connector UI specifically,
> leave `cloudflare_access_team_hostname`/`cloudflare_access_aud` blank and use `oauth_login_username`/
> `oauth_login_password` instead — you can still put a *plain* (non-native) Cloudflare
> Access Application in front at the edge for an outer Google-gated layer; the app
> itself only reacts to `cloudflare_access_team_hostname`/`cloudflare_access_aud` being set, so it
> never knows Access is also there unless you tell it to validate the JWT directly.
> Just be clear with yourself about what's actually authenticating the *client*:
> with this combination, that's still the shared `oauth_login_username`/`oauth_login_password`
> pair, not your Google identity — Access only gates interactive browser traffic in
> front of it.

> **Local-only unauthenticated mode**: if `tunnel_mode: none`, port 8420 does
> _not_ require a bearer token. This is acceptable on a trusted local network.
> Any external path — Tailscale, HTTPS proxy, or Cloudflare Tunnel — enforces auth.

#### Allowed hosts (`mcp_allowed_hosts`)

Separately from authentication, `obsidian-vault-mcp` enforces DNS-rebinding protection:
it rejects any request whose `Host` header isn't on an allowlist, with `Invalid Host
header` (HTTP 421) — **before** your request ever reaches the auth/JWT check above, so
this can bite even with authentication fully correct. `127.0.0.1`, `localhost`, and
`[::1]` are always allowed; any other hostname needs to be listed explicitly in
`mcp_allowed_hosts` (comma-separated for more than one), matching the `Host` header
your clients will actually send — e.g. `homeassistant.local:8420`, your Tailscale
hostname, or your Cloudflare Tunnel hostname (`hostname.example.com`). Entries must match
exactly; only a trailing `:*` wildcards the port specifically — **there is no "allow any
host" value**, so leaving this blank effectively locks the server to local-only access
regardless of `tunnel_mode`.

#### Tunnel mode (`tunnel_mode`)

| Value | Description | Auth requirement |
|---|---|---|
| `none` (default) | Port 8420 on your local network only | None required (warns if unset) |
| `tailscale` | Add-on joins your tailnet; set `tailscale_auth_key` | **`mcp_auth_token` required** |
| `https` | Expects an external reverse proxy; set `tls_cert_path` / `tls_key_path` | **`mcp_auth_token` required** |
| `cloudflare` | Traffic arrives via a Cloudflare Tunnel — see below | **`cloudflare_access_team_hostname`+`cloudflare_access_aud`** (real per-user auth), or **`mcp_auth_token`** |

Only `cloudflare` mode (with `cloudflare_access_team_hostname`/`cloudflare_access_aud` set) offers real
per-user auth. `tailscale` and `https` both rely on `mcp_auth_token` alone — Tailscale
network membership or "traffic arrived via a reverse proxy" only prove *where* a
request came from, not *who* sent it, so pair `tailscale` with Tailscale's own
identity-aware ACLs if you want real per-user auth there too.

> **Note on Home Assistant Ingress**: this add-on does not use HA's built-in
> ingress panel for the MCP server. HA ingress authenticates the *browser* (via
> your HA session or a Home Assistant access token) but has no way to also
> supply the vault's own `mcp_auth_token`/OAuth credential to a downstream
> service — a remote MCP client can only send one `Authorization` header, and
> HA's own auth and this add-on's auth are deliberately separate secrets. Use
> `tunnel_mode: tailscale`, `https`, or `cloudflare` for authenticated remote
> access instead.

#### Cloudflare Tunnel (`tunnel_mode: cloudflare`)

This add-on does **not** run a `cloudflared` client itself — tunnel connectivity is
managed by a separate `cloudflared` add-on. Setting `tunnel_mode: cloudflare` here only
affects auth validation; you still need to configure the tunnel and hostname routing in
the `cloudflared` add-on/Cloudflare dashboard yourself, pointing the public hostname at
`http://localhost:8420` on this add-on's host.

**Recommended: gate the tunnel hostname with Cloudflare Access + an identity provider**
so requests are authenticated by a real login, not just a shared secret:

1. **Add an identity provider**: Zero Trust dashboard → **Settings → Authentication**,
   add e.g. **Google** (works with any Google account, not just Workspace).
2. **Create a self-hosted Access application** for your tunnel hostname: **Access
   controls → Applications → Create new application → "Self-hosted and private"**.
3. **Add an Allow policy** — e.g. rule type **Emails**, value = your specific address(es) —
   so only you pass.
4. **Set `cloudflare_access_team_hostname` and `cloudflare_access_aud`** in this add-on's config:
   - `cloudflare_access_team_hostname`: the full hostname, not just your team name —
     `your-team.cloudflareaccess.com`.
   - `cloudflare_access_aud`: the Application Audience (AUD) tag shown on the Access
     application's **Overview** tab.

   With both set, `obsidian-vault-mcp` validates Cloudflare Access's JWT directly —
   its own bearer/OAuth routes aren't even mounted in this mode, so **`mcp_auth_token`
   is not needed at all**. This is the recommended setup: Access + your identity
   provider become the sole, real per-user auth gate, with no shared secret duplicated
   at the application layer. The one tradeoff: an MCP client that needs its own
   interactive OAuth login (e.g. Claude.ai's connector UI) can't be used this way —
   see [Connecting Claude.ai](#connecting-claudeai) below.
5. **Also protect the Cloudflare Tunnel's public hostname itself** (not just the Access
   Application) by enabling **"Protect with Access"** on the tunnel's public hostname
   config and pasting in the same AUD tag — this makes `cloudflared` validate the Access
   JWT before ever proxying to this add-on, as a second check in front of the first.
6. **Set `mcp_allowed_hosts` to your tunnel hostname** (e.g. `hostname.example.com`) —
   see [Allowed hosts](#allowed-hosts-mcp_allowed_hosts) above. This is a separate check
   from everything above and still applies even with Access/JWT validation fully
   correct; skipping it fails closed with `Invalid Host header`.

If you'd rather not set up Cloudflare Access, leave `cloudflare_access_team_hostname`/
`cloudflare_access_aud` blank and `cloudflare` mode falls back to requiring `mcp_auth_token`,
same as `tailscale`/`https` — a shared secret rather than a real login, since "this
request came through the Cloudflare Tunnel" alone only proves *where* a request came
from, not *who* sent it.

#### Connecting Claude.ai

In Claude.ai → Settings → Integrations → Add MCP Server:

- **URL**: `http://<ha-ip>:8420/` (or your Tailscale/HTTPS/Cloudflare Tunnel URL)
- **Auth**: Bearer token or OAuth 2.1 depending on what you configured above

Claude.ai's connector UI does a full OAuth authorization-code flow with dynamic client
registration — it needs `oauth_login_username`/`oauth_login_password` set (see
[Authentication](#authentication) above) and will **not** work against a hostname in
native Cloudflare Access mode (`cloudflare_access_team_hostname`/`cloudflare_access_aud` both set);
that mode doesn't mount the `/oauth/register`/`/oauth/authorize` endpoints it needs.

---

### Optional: reMarkable Cloud Sync

Set `enable_remarkable: true` to sync your reMarkable documents into your
Obsidian vault. This is a **one-way sync**: reMarkable → Obsidian.

#### Step 1: Register your device

Device registration and cloud sync are both handled by [`rmapi`](https://github.com/ddvk/rmapi),
the actively-maintained reMarkable Cloud CLI this add-on wraps — the same
pattern used for `obsidian-headless` and `obsidian-web-mcp`. There is no
device-token config field; `rmapi` manages its own credentials.

The add-on always serves a registration UI at **`http://<your-ha-ip>:8421/`**.
You do not need `enable_remarkable: true` to use this page — registration is
always available so you can pair your device before enabling sync.

1. Open that URL in your browser
2. Enter the 8-character code from the step below and submit — this is piped
   directly to `rmapi`, which completes registration and saves its own
   credentials to `/data/rmapi/`

**To get your pairing code:**
- Go to `https://my.remarkable.com/device/desktop/new`
- Click the **Tablet** tab
- Copy the 8-character lowercase code shown (e.g. `xxxxxxxx`) — it expires in ~5 minutes

If no device is registered yet, the sync loop waits silently until one is —
no crash or restart loop.

#### What gets synced

For each document on your reMarkable the sync engine creates:

- **`<vault>/reMarkable/<folder>/<Document Name>.md`** — a Markdown note with
  YAML front-matter (title, modified date, page count, tags, reMarkable ID)
  and a metadata table
- **`<vault>/reMarkable/<folder>/<Document Name>.pdf`** — the embedded PDF
  (for uploaded PDFs and annotated documents)
- **`<vault>/reMarkable/index.md`** — an index of all documents, updated on
  every sync

The full folder hierarchy from your reMarkable is preserved. Only documents
whose cloud version has changed are re-downloaded (cached in `/data/remarkable-sync/`).

#### Sync interval

Documents are checked every `remarkable_sync_interval` seconds (default: 300).
The vault sub-directory can be changed with `remarkable_output_dir` (default: `reMarkable`).

#### Label mapping

reMarkable labels on a document become Obsidian tags in the note's front-matter.
Two options control how:

| Option | Description |
|---|---|
| `remarkable_tag_prefix` | Prepended to every reMarkable label. E.g. `"remarkable:"` turns the label `mylabel` into the Obsidian tag `remarkable:mylabel`. Leave blank (default) to overlay reMarkable labels into Obsidian tags unchanged. |
| `remarkable_extra_tags` | Comma-separated tags added to **every** document synced from reMarkable, regardless of its own labels — e.g. `remarkable` to mark all synced notes for easy filtering in Obsidian. |

Both can be combined: with `remarkable_tag_prefix: "rm:"` and `remarkable_extra_tags: "remarkable"`,
a document labelled `work` gets the tags `rm:work` and `remarkable`.

#### Optional: OCR for handwritten notebooks

Handwritten notebooks are synced as stub notes by default. To transcribe them,
point the add-on at a Home Assistant OCR endpoint:

| Option | Description |
|---|---|
| `ha_ocr_url` | Full URL to a HA webhook or REST endpoint that accepts `{"image": "<base64 PNG>"}` and returns `{"text": "..."}` |
| `ha_ocr_token` | Long-lived HA access token (not needed for unauthenticated webhooks) |
| `ha_ocr_entity` | Optional `image_processing` entity ID to include in the OCR payload |

Transcribed text appears under a `## Content (OCR)` section in the note,
with pages separated by `---`.

---

### Optional: Git-Tracked Vault Subdirectories

If part of your vault is itself a git repository on another device (e.g. a
folder you `git clone`d on your Mac and edit directly in Obsidian), Obsidian
Sync does not propagate the `.git/` metadata — the headless daemon here has
no way to `git pull` a repo it was never given credentials for.

Set `enable_git_sync: true` and list repos in `git_repos`, one per line:

```
<vault-relative-path>|<remote-url>[|<branch>]
```

Example:

```
Homelab|https://github.com/conallob/homelab.git
Professional Artifacts|https://github.com/conallob/professional-artifacts.git|main
```

Branch defaults to `main` if omitted. Blank lines and lines starting with
`#` are ignored.

| Option | Description |
|---|---|
| `enable_git_sync` | Turn the periodic pull loop on |
| `git_repos` | Repo list, one per line (see format above) |
| `git_sync_interval` | Seconds between fetch/pull cycles (default: 900) |
| `git_auth_token` | Fine-grained GitHub PAT (read-only, scoped to just the private repos you list) — only needed for private repos |

#### How it works

The `.git` metadata for each repo lives **outside** the vault, at
`/data/git-mirrors/<name>.git` — Obsidian Sync never sees it, so there's
nothing for it to sync, exclude, or conflict on. The actual files stay
ordinary vault content at `<vault>/<path>`, using
[`git --git-dir=... --work-tree=...`](https://git-scm.com/docs/git#Documentation/git.txt---git-dirltpathgt),
the standard technique for tracking a directory with git without a `.git`
folder inside it.

- **First run** adopts the existing directory: `git init` into the external
  mirror, fetch, then `git reset --hard origin/<branch>`. This only touches
  files tracked at that commit — any other files already in the folder (from
  Obsidian Sync) are left alone.
- **Subsequent runs** fetch and `git merge --ff-only`. If the vault copy has
  diverged (e.g. you edited a tracked file via Obsidian on another device and
  it doesn't fast-forward cleanly), the sync is **skipped** rather than
  merging or overwriting — resolve it manually by `git`-ing into the mirror
  directly with the same `--git-dir`/`--work-tree` flags.
- The GitHub token, if set, is passed per-request as an HTTP auth header
  (`git -c http.extraheader=...`) and is never written to the mirror's
  on-disk git config.

This is **poll-only** — repos are checked every `git_sync_interval` seconds,
not pushed to on a webhook. If you need faster propagation, trigger a manual
sync by restarting the add-on, or lower the interval.

---

### Troubleshooting

| Symptom | Fix |
|---|---|
| Logs show `No Obsidian auth token found` | Open `http://<ha-ip>:8422/` and sign in — token is saved automatically |
| Logs show `vault_name is required` | Set `vault_name` in the add-on config |
| Sync fails with auth error | Token may have expired — re-run the token generator at port 8422 |
| `vault_password` error | Set `vault_password` if your vault uses E2E encryption |
| MCP server won't start | Set `mcp_auth_token` (required for every `tunnel_mode` except `none`, and `cloudflare` without `cloudflare_access_team_hostname`/`cloudflare_access_aud` set) |
| `{"error":"Server misconfigured: no auth token set"}` | Set `mcp_auth_token`, or (for `tunnel_mode: cloudflare`) set `cloudflare_access_team_hostname` + `cloudflare_access_aud` instead |
| `Invalid Host header` (HTTP 421) | Set `mcp_allowed_hosts` to the exact hostname clients connect with (e.g. `hostname.example.com`) — there is no "allow any host" value; a bare `*` does nothing |
| Claude.ai: "Couldn't register with ... sign-in service" | `cloudflare_access_team_hostname`/`cloudflare_access_aud` are both set, which unmounts the OAuth routes Claude.ai's connector needs — unset them and set `oauth_login_username`/`oauth_login_password` instead, see [Authentication](#authentication) |
| Config changes revert to defaults | Ensure `password` fields are either unset or contain a non-empty value |
| reMarkable registration returns HTTP 405 | Try a fresh pairing code — codes expire after ~5 minutes |

Full logs: **Settings → Add-ons → Obsidian Headless → Log**

---
### [OmniFocus Sync MCP](https://github.com/conallob/hassio-addons/tree/master/omnifocus-sync-mcp)

**Version**: 0.4.1

HTTP interface to a Model Context Protocol server for OmniFocus, synced via Omni Sync Server (no Mac or OmniFocus app required)

### Overview

This add-on runs [`omnifocus-sync-mcp`](https://github.com/rosskukulinski/omnifocus-sync-mcp)
— a headless [Model Context Protocol](https://modelcontextprotocol.io/) server
that reads and writes your OmniFocus tasks directly via Omni Sync Server
(WebDAV + client-side end-to-end decryption). No Mac, no OmniFocus app, and
no local automation running on a Mac are required — only your Omni Sync
Server (OmniFocus > Sync) account credentials.

Upstream only implements the MCP **stdio** transport (for tools like Claude
Desktop that spawn a local process). This add-on wraps it with
[`supergateway`](https://github.com/supercorp-ai/supergateway) to expose it
as **streamable HTTP** instead, so any MCP client on your network — or a tool
running through the Home Assistant ingress panel — can reach it over HTTP.
Since `supergateway` itself has no concept of authenticating incoming
requests, a small reverse proxy (`auth-proxy`, its own add-on service) sits
in front of it and enforces `auth_mode` before forwarding anything through —
see that option below.

**Endpoint**: `http://<home-assistant-host>:8642/mcp` (streamable HTTP).
The ingress panel proxies the same endpoint through the HA sidebar. Either
way, requests must satisfy `auth_mode` (see below) or they're rejected with
`401 Unauthorized` before ever reaching `supergateway` or OmniFocus.

---

### Options

#### Option: `sync_username` / `sync_password`

**Required.** The same account name and password you use for
`OmniFocus > Sync` in the OmniFocus app itself.

#### Option: `encryption_passphrase`

Omni Sync Server databases are end-to-end encrypted. OmniFocus derives the
encryption passphrase from your sync password by default — leave this blank
unless you explicitly set a *separate* encryption passphrase in OmniFocus's
sync settings.

Default: `""` (falls back to `sync_password`)

#### Option: `sync_url`

Override the Omni Sync Server endpoint. Only needed for a self-hosted WebDAV
server instead of Omni Group's own sync service.

Default: `""` (upstream default: `https://sync.omnigroup.com`)

#### Option: `database`

The database filename on the sync server, if you use something other than
the default.

Default: `""` (upstream default: `OmniFocus.ofocus`)

#### Option: `client_name`

The client identifier this add-on registers with Omni Sync Server, visible
in OmniFocus's "Manage synced clients" list.

Default: `""` (add-on sets `omnifocus-sync-mcp@home-assistant`)

#### Option: `read_only`

When enabled, refuses all writes (task creation, edits, completion,
deletion) — the MCP server can only read and list tasks.

Default: `false`

#### Option: `auth_mode`

How the `:8642` endpoint authenticates incoming requests, before they ever
reach `supergateway` or your OmniFocus data. One of:

| Value | Behavior |
|-------|----------|
| `bearer` **(default)** | Requests must carry `Authorization: Bearer <bearer_token>`, checked with a constant-time comparison against the configured `bearer_token`. |
| `oauth2_introspection` | Requests must carry `Authorization: Bearer <token>`; that token is validated by calling your OAuth 2.0 authorization server's [RFC 7662](https://www.rfc-editor.org/rfc/rfc7662) token introspection endpoint (`oauth2_introspection_url`) and requiring `"active": true` in the response. |
| `none` | No auth — anyone who can reach `:8642` can read/write your OmniFocus tasks. Only use this if you're already restricting network access to this port yourself (e.g. a firewalled LAN, or a VPN-only exposure), since ingress itself does not add its own authentication layer for this kind of non-interactive API endpoint. |

Since this add-on has no browsable UI, the ingress panel entry exists mainly
so the add-on has a presence in the HA sidebar for status/logs — actual usage
is an MCP client (Claude Desktop, a script, etc.) connecting directly to
`:8642/mcp` with credentials, and `auth_mode` applies identically whether the
request arrives via ingress or directly.

Default: `bearer`

#### Option: `bearer_token`

The shared secret required when `auth_mode` is `bearer`. Generate a long
random value yourself (e.g. `openssl rand -hex 32`) and configure the same
value in your MCP client as an `Authorization: Bearer <token>` header.

Default: `""` (**required** when `auth_mode` is `bearer`; the add-on refuses
to start without it)

#### Option: `oauth2_introspection_url`

Your OAuth 2.0 authorization server's token introspection endpoint (RFC
7662), used only when `auth_mode` is `oauth2_introspection`. The auth proxy
POSTs `token=<the client's bearer token>&token_type_hint=access_token` to
this URL and requires a JSON response containing `"active": true`.

Default: `""` (**required** when `auth_mode` is `oauth2_introspection`)

#### Option: `oauth2_introspection_auth_header`

Many authorization servers require the introspection *call itself* to be
authenticated (as the OAuth client, not the end user) — e.g.
`client_id`/`client_secret` sent as HTTP Basic auth. If your server needs
this, set the full `Authorization` header value here (for example
`Basic base64(client_id:client_secret)` or `Bearer <a static service token>`)
and the auth proxy sends it on every introspection request. Leave blank if
your introspection endpoint doesn't require its own auth.

Default: `""`

#### Option: `listen_address`

The address the `:8642` endpoint (the auth proxy — see Options above)
binds to *inside the add-on's own container*.

**Leave this at the default (`0.0.0.0`, all of the container's own
interfaces) unless you have a specific reason to change it.** In practice
there are only two values that actually work:

- `0.0.0.0` (default) — binds every interface the container has, which is
  what makes the add-on reachable at all, whether via the ingress panel or
  Home Assistant's Network port mapping.
- `127.0.0.1` — makes the endpoint reachable only from *inside this add-on's
  own container* — not from the Supervisor host, not from another add-on,
  and **not from the Home Assistant ingress panel**, which connects to the
  container over its internal Docker network address, never `127.0.0.1`.
  Only set this if nothing outside the container needs to reach it, which is
  unusual for an add-on.

**A LAN address owned by the Supervisor host itself (e.g. `192.168.1.3`) will
fail to bind** with `EADDRNOTAVAIL`, even though that's a real, routable
address on your network: this add-on runs under Home Assistant's default
container networking, where the container has its own network namespace and
never owns any address the host itself owns — only `0.0.0.0`/`127.0.0.1` and
the container's own internal Docker bridge address exist inside it. Reaching
this add-on from a specific host-owned LAN interface, or fronting it with
your own reverse proxy running directly on the host network, would require
Home Assistant's host networking mode (`host_network: true`), which this
add-on does not currently declare — the add-on is already reachable on your
LAN today through Home Assistant's own Network/port-mapping settings, with
no `listen_address` change needed for that.

This is a **host/IP only** — do not append a port (`192.168.1.3:48642`).
The internal container port is fixed at `8642` by `config.yaml` (both the
ingress panel and the host port mapping target that exact port), so it
can't be changed here; a `host:port` or `[ipv6]:port` value is accepted for
convenience, but the port part is only logged as a warning and then
discarded, not applied. To expose this add-on on a different *external*
port, use this add-on's own **Network** settings in Home Assistant (which
remap the host-side port to the container's fixed `8642` — no add-on
configuration needed for that).

Default: `0.0.0.0`

---

### Ports

| Port | Purpose |
|------|---------|
| 8642 | Auth-proxied streamable-HTTP MCP endpoint (ingress; also usable directly, e.g. from another device's MCP client). Requests must satisfy `auth_mode` — see Options above. `supergateway` itself only listens on `127.0.0.1:8643`, inside the container, and is never reachable directly. |

### Persistent Storage

Sync client state (the local encrypted database cache and sync cursor) is
kept at `/data/omnifocus-sync-mcp/client.json` inside the add-on's own
persistent `/data`, so it survives add-on restarts and updates without
needing any `/config` or `/share` mapping.

### Build Note

`rosskukulinski/omnifocus-sync-mcp` has no Dockerfile and no tagged releases
(its own `package.json` is still `0.1.0`), so the image builds by cloning
the source at the git ref pinned in `build.yaml`'s `OMNIFOCUS_SYNC_MCP_REF`
build argument (a commit SHA, not "main" — see that file for how to update
it) and compiling it with `npm run build`.

**This add-on's own `version` in `config.yaml` is independent of upstream's
version** — bump it whenever this add-on's own files change (including a
new `OMNIFOCUS_SYNC_MCP_REF` pin), even if upstream's version number hasn't
moved. Supervisor keys its locally-built image cache off this add-on's
`version`; if you edit the add-on and rebuild without bumping it, Supervisor
can silently reuse the old cached image instead of actually rebuilding.

### Known Issues

This add-on has not been build- or run-verified against a live Supervisor
install (no Docker daemon was available when authoring it), and the auth
proxy's exact behavior through the ingress path prefix has not been
confirmed against a running container. If the ingress panel 404s or the
connection is refused, try connecting an MCP client directly to
`http://<home-assistant-host>:8642/mcp` (with the configured `auth_mode`
credentials) first to isolate whether the issue is ingress-proxy-specific.

### OmniFocus / omnifocus-sync-mcp Documentation

- [omnifocus-sync-mcp on GitHub](https://github.com/rosskukulinski/omnifocus-sync-mcp)
- [Model Context Protocol](https://modelcontextprotocol.io/)
- [supergateway](https://github.com/supercorp-ai/supergateway)
- [RFC 7662 — OAuth 2.0 Token Introspection](https://www.rfc-editor.org/rfc/rfc7662)

---
### [Vector](https://github.com/conallob/hassio-addons/tree/master/vector)

**Version**: 0.64.0

High-performance observability data pipeline

### Overview

Vector is a high-performance observability data pipeline. Use it to collect,
transform, and route logs and metrics from your Home Assistant instance to any
destination.

Configuration is native Vector YAML, edited directly via the add-on's
**Configuration** tab (switch it to the raw YAML editor). The `vector_config`
option holds your pipeline's `sources:`, `transforms:`, and `sinks:` exactly
as documented on [vector.dev](https://vector.dev/docs/reference/configuration/)
— there's no separate structured UI translating a handful of add-on options
into Vector config, so anything Vector itself supports is available to you
directly, with no gaps.

The add-on ships with a working default `vector_config` (tails
`/config/home-assistant.log` to the console sink) so it runs out of the box;
edit it to build whatever pipeline you need.

For multiple, git-revisioned pipeline configs instead of the single embedded
`vector_config` option, see `config_mode` below.

---

### Options

#### Option: `config_mode`

Where Vector loads its pipeline from:

| Value | Behavior |
|-------|----------|
| `embedded` **(default)** | Build `/config/vector/vector.yaml` from `vector_config` (plus `api_enabled`/`syslog_enabled`), as described below. |
| `directory` | Start Vector with [`--config-dir`](https://vector.dev/docs/reference/cli/) pointed at `config_dir` instead — a directory of `*.yaml`/`*.toml`/`*.json` files that this add-on never writes to or generates. |

`directory` mode is for running Vector against a config directory you manage
yourself outside the add-on UI entirely — for example a git checkout under
`/share`, so you can track multiple pipeline revisions in git and switch
between them with `git checkout`/`git pull`, independent of the add-on. Vector
merges every recognized file directly inside that directory (not
subdirectories) into one config, same as it would with multiple `--config`
flags.

`vector_config`, `api_enabled`, and `syslog_enabled` are **ignored** in
`directory` mode — if you need Vector's API (for ingress) or a syslog source,
include that config in a file in the directory yourself.

Switching to `directory` mode also actively clears `vector_config` (via the
Supervisor API) rather than leaving whatever pipeline was there before the
switch sitting around unused — it won't keep tracking a stale embedded
config once it's no longer in effect. Switching back to `embedded` later
means re-entering it.

Default: `embedded`

#### Option: `config_dir`

Filesystem path to the external config directory, used only when
`config_mode` is `directory`. Must be under a mapped volume — `/share/...` or
`/config/...` — since those are the only paths the container can see; a git
checkout under `/share` (e.g. `/share/vector-config`) is the typical setup.

Default: `""` (required when `config_mode` is `directory`)

#### Option: `vector_config`

Only used when `config_mode` is `embedded` (the default). Your Vector
pipeline, in native Vector YAML — `sources:`, `transforms:`, and `sinks:`.
See:

- [Sources](https://vector.dev/docs/reference/configuration/sources/)
- [Transforms](https://vector.dev/docs/reference/configuration/transforms/)
  (including [VRL](https://vector.dev/docs/reference/vrl/) via the `remap` transform)
- [Sinks](https://vector.dev/docs/reference/configuration/sinks/)

Do **not** declare a top-level `api:` key here — that's managed separately via
`api_enabled` (see below), since the add-on's ingress panel depends on it
being set to a specific address.

Example — tail Home Assistant's log and forward to Loki:

```yaml
sources:
  ha_logs:
    type: file
    include:
      - /config/home-assistant.log
    read_from: beginning

sinks:
  loki:
    type: loki
    inputs:
      - ha_logs
    endpoint: "http://192.168.1.100:3100"
    labels:
      job: home_assistant
    encoding:
      codec: json
```

Example — remote syslog server on the standard port, using `syslog_enabled`
(see below) instead of hand-writing the source. With `syslog_enabled: true`,
this `vector_config` is all you need:

```yaml
sinks:
  console:
    type: console
    inputs:
      - syslog_tcp
      - syslog_udp
    target: stdout
    encoding:
      codec: json
```

If you'd rather write the syslog source yourself — a non-standard port, for
example — `6000/tcp` and `6000/udp` are pre-mapped for that:

```yaml
sources:
  syslog_in:
    type: syslog
    mode: tcp
    address: "0.0.0.0:6000"
```

`9000/tcp` is likewise pre-mapped for a Vector-to-Vector source. Reuse any of
these ports, remap them to something else in the add-on's Network settings,
or, if you need a port that isn't pre-mapped at all, add it to this add-on's
`config.yaml` and rebuild.

If your pipeline needs a credentials file that can't be embedded inline (e.g.
a GCP service account JSON key for the `gcp_stackdriver_logs` sink), place it
under `/share` or `/config` (both read-write mapped into the container — use
the Samba or File editor add-on) and point `credentials_path` at it directly.

Default: a working pipeline — HA log file → console sink (see `config.yaml`).

#### Option: `api_enabled`

Whether the add-on injects the `api:` block Vector needs for the ingress
panel (and direct external access on port 8686) to work. Leave this on unless
you have a specific reason to disable Vector's API.

Default: `true`

#### Option: `syslog_enabled`

Turn Vector into a standard remote syslog server with no source YAML to
write: adds `syslog_tcp` and `syslog_udp` sources listening on the standard
syslog port **514** (already mapped in the add-on's Network settings) into
your `sources:` block — or adds a `sources:` block for you if `vector_config`
doesn't have one. Point your devices' syslog destination at the Home
Assistant host, port 514, enable this option, and reference `syslog_tcp` /
`syslog_udp` as inputs on whatever sink you want the data to reach.

This only *adds* those two sources; it doesn't wire them into a sink for
you, since sink choice is entirely yours. See the `vector_config` example
above.

Default: `false` (disabled)

#### Option: `log_level`

Add-on log verbosity. Possible values: `trace`, `debug`, `info`, `notice`,
`warning`, `error`, `fatal`.

Default: `info`

---

### Collecting other add-ons' logs (`journald`)

The add-on has read-only access to the host journal (`journald: true`) and
includes `journalctl`, so a `journald` source can read what Supervisor logs for
every add-on. Add-on log lines have `SYSLOG_IDENTIFIER` set to the container
name (`app_<hash>_<slug>`, `addon_<hash>_<slug>` on older Supervisors).
Vector's `include_matches` takes exact values only, so read the whole journal
and filter in a `filter` transform:

```yaml
sources:
  addon_logs:
    type: journald
    journal_directory: /var/log/journal
    current_boot_only: true

transforms:
  addon_logs_only:
    type: filter
    inputs: [addon_logs]
    condition: |
      id = string(.SYSLOG_IDENTIFIER) ?? ""
      (starts_with(id, "app_") || starts_with(id, "addon_")) && id != "app_<hash>_vector"
```

Exclude this add-on's own identifier, or its own log lines (including errors
from its sinks) are fed back into the pipeline. The journal can be large: filter
by `PRIORITY` or identifier before a paid sink.

### Ports

| Port | Purpose |
|------|---------|
| 8686 | Vector API (when `api_enabled: true`) |
| 514/tcp, 514/udp | Standard syslog server (when `syslog_enabled: true`) |
| 6000/tcp, 6000/udp | Available for a syslog source on a custom port, if defined in `vector_config` |
| 9000/tcp | Available for a Vector-to-Vector source, if defined in `vector_config` |

These are pre-declared so they can be mapped from the add-on's Network
settings; whether they're actually listened on depends on `syslog_enabled`
(for 514) or on whether your `vector_config` defines a source bound to them
(for the others).

### Mapped Volumes

| Path | Access | Description |
|------|--------|-------------|
| `/config` | read-write | Home Assistant configuration and logs |
| `/share` | read-write | Shared storage between add-ons |
| `/ssl` | read-only | SSL certificates |

### Vector Documentation

- [Vector documentation](https://vector.dev/docs/)
- [VRL reference](https://vector.dev/docs/reference/vrl/)
- [Sources](https://vector.dev/docs/reference/configuration/sources/)
- [Sinks](https://vector.dev/docs/reference/configuration/sinks/)

---
