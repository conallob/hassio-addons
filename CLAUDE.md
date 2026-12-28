# hassio-addons — Claude Code Instructions

This repository contains custom Home Assistant add-ons maintained by Conall O'Brien.

## Repository Structure

```
hassio-addons/
├── repository.json          # Add-on store metadata
├── agentgateway/            # agentgateway MCP gateway
├── cloudprober/             # Cloudprober synthetic probes
├── myfitnesspal-mcp/        # MyFitnessPal MCP server
├── ntfy/                    # ntfy push notification server
└── vector/                  # Vector observability pipeline
```

## Add-on Development Conventions

### Base Images

All add-ons **must** use the official Home Assistant base images via `BUILD_FROM` ARG:

```dockerfile
ARG BUILD_FROM
FROM ${BUILD_FROM}
```

Available bases (from `ghcr.io/home-assistant/`):
- `aarch64-base-debian:bookworm` / `amd64-base-debian:bookworm` — Debian with s6-overlay
- `aarch64-base:latest` / `amd64-base:latest` — Alpine with s6-overlay

Third-party images (e.g. `timberio/vector`, `binwiederhier/ntfy`) must **not** be used as the base; instead copy binaries from them in a multi-stage build.

### s6-overlay Init System

Home Assistant add-ons use [s6-overlay v3](https://github.com/just-containers/s6-overlay) for process supervision. Services live in:

```
rootfs/etc/s6-overlay/s6-rc.d/<service-name>/
    run     # executable service script (longrun) or oneshot script
    type    # file containing "longrun" or "oneshot"
```

A `user/contents.d/<service-name>` empty file registers the service with the bundle.

### Initialization Scripts

One-time init runs from `rootfs/etc/cont-init.d/*.sh` (alphabetical order). Use `bashio` helpers:

```bash
#!/usr/bin/with-contenv bashio
value=$(bashio::config 'option_name')
bashio::log.info "message"
bashio::log.fatal "message"
bashio::exit.nok   # exits with failure
```

### config.yaml Required Fields

| Field | Notes |
|-------|-------|
| `name` | Display name |
| `version` | Must match binary/image version |
| `slug` | Unique identifier, lowercase |
| `init: false` | Always set — HA does not use legacy init |
| `arch` | List: `aarch64`, `amd64` |
| `startup` | Typically `services` |
| `map` | Volume mounts: `config:rw`, `ssl:ro`, `share:rw` |

### Ingress

To expose a web UI through the HA sidebar:

```yaml
ingress: true
ingress_port: <port>  # port the service listens on inside the container
```

The service must listen on `0.0.0.0:<ingress_port>` (not `127.0.0.1`). HA proxies requests with a path prefix; the service must handle this correctly (use `behind-proxy: true` or equivalent).

Do **not** map ports 80 or 443 if the service does not actively use them — HA may have its own listeners on those ports.

---

## Add-on Status

### ntfy (`ntfy/`)

- **Version**: 2.37.2
- **Binary source**: `binwiederhier/ntfy:v2.37.2` (multi-stage copy)
- **Base image**: `ghcr.io/home-assistant/aarch64-base-debian:bookworm`
- **Ingress port**: 2586
- **Known issue**: HTTP 502 on WebUI — likely caused by ntfy not receiving the correct ingress base path or `base-url` not being set, causing asset/redirect failures through the HA ingress proxy. The `behind-proxy: true` flag is set but ntfy also needs the `base-url` to match the full ingress URL for the web UI to load correctly. Investigate setting `base-url` dynamically from `bashio::addon.ingress_url`.
- **Optional external ports**: 80 (ACME), 443 (HTTPS) — only needed when Let's Encrypt or manual SSL is configured.
- **`extra_config_path`**: an additional `server.yml` file, relative to `/config` (a git-managed checkout). ntfy's config has no native include, so `ntfy.sh` appends it after the generated settings, refusing to start if it redefines a key the add-on already manages (`base-url`, `listen-http`, `listen-https`, `cert-file`, `key-file`, `behind-proxy`, `cache-file`, `cache-duration`, `auth-file`, `attachment-cache-dir`, `auth-default-access`, `upstream-base-url`, `log-level`, `log-format`, `keepalive-interval`).

### vector (`vector/`)

- **Version**: 0.62.0, tracking upstream Vector releases directly (https://github.com/vectordotdev/vector/releases).
- **Base image**: `ghcr.io/home-assistant/{arch}-base-debian:bookworm`, s6-overlay, Vector binary copied in from `timberio/vector:${VECTOR_VERSION}-debian` in a multi-stage build.
- **Distribution**: `config.yaml` declares `image: "ghcr.io/conallob/vector-{arch}"` — this repo's CI (`build.yml`) builds and pushes that image on every merge to `main`, so Supervisor pulls a prebuilt image and offers normal Updates (gated on the `version` field changing) instead of only building from source on-device.
- **Configuration**: minimal by design — only `log_level`, `api_enabled`, `syslog_enabled`, `config_mode`, and `config_dir` are structured add-on options. The actual pipeline (`sources:`/`transforms:`/`sinks:`) is written directly in native Vector YAML via the `vector_config` option (edited through the add-on's raw YAML config editor), so anything Vector itself supports is available with no translation layer. `syslog_enabled` is the one convenience exception: it merges `syslog_tcp`/`syslog_udp` source entries (port 514) into whatever `sources:` block is in `vector_config`, since hand-writing a syslog source is the one piece of boilerplate common enough to justify a toggle — the user still wires those source IDs into a sink themselves. Ports `514/tcp+udp`, `6000/tcp+udp`, and `9000/tcp` are pre-mapped in `config.yaml` for common source ports (syslog standard/custom, Vector-to-Vector); a pipeline can bind any of them without further add-on changes.
- **`config_mode`**: `embedded` (default, described above) or `directory`, which starts Vector with `--config-dir` against `config_dir` (e.g. a git-managed checkout under `/share`) instead of generating `vector.yaml` at all — lets multiple pipeline revisions be tracked in git and swapped independently of the add-on. `vector_config`/`api_enabled`/`syslog_enabled` are ignored in this mode; the run script (`rootfs/etc/s6-overlay/s6-rc.d/vector/run`) picks `--config` vs `--config-dir` based on it, and `vector.sh` skips config generation entirely when it's `directory`. It also actively clears `vector_config` via the Supervisor API (`POST /addons/self/options`) when switching into `directory` mode, so it doesn't keep tracking a stale embedded pipeline while unused.
- **`journald`**: `config.yaml` sets `journald: true` (read-only `/var/log/journal`) and the image installs `systemd` for `journalctl`, so a Vector `journald` source can read other add-ons' logs (see `vector/DOCS.md`). Not run-verified against a live Supervisor: the Debian bookworm `journalctl` (systemd 252) reading journal files written by the host's newer systemd is untested.
- **Known issues**: none currently tracked.

### alloy (`alloy/`)

- **Version**: 1.23.0, tracking upstream Grafana Alloy releases one-to-one, so an add-on-only change (such as `homeassistant_api`) does not change it and the installs must rebuild the add-on (`FROM grafana/alloy:v1.23.0` is a literal tag so Dependabot can bump it; bump `config.yaml` `version` in the same PR, which the 1.22.1 Dependabot PR missed; this PR corrected it).
- **`homeassistant_api: true`** is required for the Supervisor proxy to Core (`http://supervisor/core/api/prometheus`); without it the Supervisor logs `Not permitted API access: <slug>` and every scrape is `up == 0`.
- **Purpose**: Grafana Alloy observability pipeline, configurable to collect:
  - Home Assistant Prometheus metrics (scrape `http://supervisor/core/api/prometheus` with HA token)
  - Home Assistant log forwarding (loki-compatible output)
  - Both simultaneously
- **Status**: Implemented — Dockerfile, s6-overlay service, and init script (`alloy/rootfs/etc/cont-init.d/alloy.sh`) generating config from add-on options are in place.
- **`stability_level`** (default `generally-available`): passed to `alloy run --stability.level`. Needed for public-preview components such as `otelcol.auth.google`, which Alloy otherwise refuses to load. Exported to the run script through `/var/run/s6/container_environment/ALLOY_STABILITY_LEVEL`.
- **`google_credentials_path`**: a credentials file relative to `/config` (same containment check as `extra_config_path`, fatal if missing), exported as `GOOGLE_APPLICATION_CREDENTIALS` for Application Default Credentials. `alloy.sh` removes a value left from an earlier start. With `extra_config_path` set, `collect_prometheus`/`collect_logs`/`alloy_config` may all be empty (the generated file is then empty).
- **`extra_config_path`**: an extra `.alloy` file, or directory of them, relative to `/config` (a git-managed checkout). Alloy natively loads every `*.alloy` file in a directory as one combined config (`alloy run <dir>`, component names must be unique across files), so `alloy.sh` stages its own generated (or `alloy_config`) file plus the extra file(s) into `/etc/alloy/config.d/` and the run script points `alloy run` at that directory instead of a single file — the merge itself is Alloy's, not a custom step.

### calibre-web-automated (`calibre-web-automated/`)

- **Version**: 4.0.8, tracking upstream Calibre-Web Automated releases one-to-one (https://github.com/crocodilestick/Calibre-Web-Automated/releases) — `config.yaml`'s `version` is always the CWA release bundled; bump it and `build.yaml`'s `CWA_VERSION` (the exact upstream git tag) together.
- **Base image**: `ghcr.io/home-assistant/{arch}-base-debian:bookworm`, s6-overlay. Unlike ntfy/vector, this isn't a single binary copied from a third-party image — CWA's own source, Calibre, and kepubify are each fetched from their original upstream sources (GitHub tag tarball, calibre-ebook.com release, kepubify GitHub release) and built directly on the HA base, since upstream's own image is built on `ghcr.io/linuxserver/baseimage-ubuntu` rather than a single portable binary.
- **s6 services**: reuses CWA's own `s6-rc.d` service tree (`cwa-init`, `svc-calibre-web-automated`, `cwa-ingest-service`, `metadata-change-detector`, `cwa-auto-library`, `cwa-auto-zipper`, `cwa-checksum-backfill`, `cwa-process-recovery`, `calibre-binaries-setup`) copied in from upstream almost unmodified, with the linuxserver-only `init-config`/`init-adduser` dependency links (which don't exist on the HA base) stripped out. `cwa-ingress-proxy` (this add-on's own, added on top) runs a small `nginx-light` reverse proxy dedicated to ingress traffic — see Ingress below.
- **Configuration**: minimal by design, matching CWA's own philosophy of managing everything else through its own web UI/database once running. `library_dir` and `ingest_dir` (both relative to `/share`) are the only paths a user needs to set; `network_share_mode` switches the ingest watcher and metadata change detector to polling instead of `inotify` when `/share` is itself a network mount.
- **Ingress**: CWA (Flask) generates root-absolute links (`/static/...`, redirects to `/`), and Supervisor's ingress proxy strips the `/api/hassio_ingress/<token>` prefix before forwarding to the add-on without sending any header identifying it (no `X-Ingress-Path`/`X-Forwarded-Prefix`/`X-Forwarded-Host`) — those links then escape the ingress iframe and 404 against Home Assistant's own frontend router. CWA's `ReverseProxied` middleware fixes this given the prefix via `X-Script-Name`, so `config.yaml`'s `ingress_port` (8084) points at a dedicated `nginx-light` proxy (`cwa-ingress-proxy` service, config templated by `rootfs/etc/cont-init.d/calibre-web-automated-ingress.sh` from `rootfs/etc/nginx/cwa-ingress.conf.template`, using `bashio::app.ingress_entry`) that injects `X-Script-Name` and forwards to CWA's own server on 8083 — the same port still used, unchanged, for direct (non-ingress) access via `ports:`.
- **Known issues**: this is a best-effort initial port — it has not been build- or run-verified against a live Supervisor install (no Docker daemon was available when authoring it). Full RAR5 extraction requires the proprietary `unrar` binary, which isn't packaged for Debian; the build falls back to `unrar-free` (RAR3-era support only) when available.

### agentgateway (`agentgateway/`)

- **Purpose**: runs [agentgateway](https://agentgateway.dev) as a single OAuth-protected MCP endpoint in front of several MCP servers, so one hostname and one auth layer cover them all. Each backend gets its own path; several devices can be federated into one path with prefixed tool names.
- **Version**: 1.8.1, tracking upstream releases one-to-one (`FROM ghcr.io/agentgateway/agentgateway:v1.8.1` is a literal tag so Dependabot can bump it; bump `config.yaml` `version` in the same PR). Add-on-only changes do not change it (no suffix): rebuild the local add-on to pick them up. Image tags upstream are `v<version>`.
- **Base image**: `ghcr.io/home-assistant/{arch}-base-debian:trixie` (not bookworm like the others): upstream builds the binary on a trixie toolchain, so bookworm's older glibc may not run it. The Dockerfile runs `agentgateway --version` at build time so a glibc mismatch fails CI, not the Supervisor.
- **Configuration**: `agentgateway_config` is native agentgateway YAML, used verbatim (its JSON Schema is at https://agentgateway.dev/schema/config; unknown fields are rejected). `secrets` is a list of `{name, value}` written to `/data/secrets/<name>` (0600, no trailing newline) for the config to reference with `file:` — upstream hot-reloads file references. The list is read with `jq` from `/data/options.json`, not `bashio::config` (see the cloudprober note on lists). `rootfs/etc/cont-init.d/agentgateway.sh` fails fast through `agentgateway --validate-only`, which also checks that referenced files exist.
- **Start order**: `rootfs/etc/s6-overlay/s6-rc.d/agentgateway/dependencies.d/legacy-cont-init` (empty file) orders the longrun after s6-overlay's `legacy-cont-init` oneshot, which runs `/etc/cont-init.d/*.sh`. Without it s6-rc starts the gateway concurrently with init, so it loaded the *previous* boot's `/data/agentgateway/config.yaml` and the file watcher never saw init's rewrite: a config change took two restarts (seen 2026-12-28; a stale file referencing missing `/data/secrets` files also crash-looped the first process, hiding the race). The bundle name was checked against the base image (s6-overlay 3.2.3.2: `legacy-cont-init`, depends only on `fix-attrs`, so no cycle). Not yet confirmed on a Supervisor: after one restart the log should show init's `agentgateway_config is valid` before `Starting agentgateway with`.
- **Gotchas found while building it**: (1) `IPV6_ENABLED=false` is set in the run script — the HA container network typically has no IPv6 and agentgateway otherwise exits with `Address family not supported by protocol`. (2) With no session key set, agentgateway writes a generated one *into the config file*; the add-on instead generates `/data/agentgateway/session.key` once and passes it as `SESSION_KEY`, so the user's config is never modified. (3) mcpAuthorization rules are allow-rules matched on the *bare* tool name even when tools are listed with their target prefix; denying a tool means a negated rule. A denied call returns `unknown resource`. (4) There is no inbound auth unless the Cloudflare options are set or the config adds `jwtAuth`/`mcpAuthentication`.
- **Cloudflare Access**: `cloudflare_access_team_hostname` + `cloudflare_access_aud` (both or neither) make `rootfs/etc/cont-init.d/agentgateway.sh` append a gateway-wide `policies:` entry targeting `default/default` with `jwtAuth` — issuer `https://<team>`, JWKS `https://<team>/cdn-cgi/access/certs`, audience the AUD tag, `preserveToken: true` (the validated JWT is forwarded to backends; by default agentgateway strips it, which made the Obsidian add-on's own Access check return 401), read from the `Cf-Access-Jwt-Assertion` header Access sets on every request it authenticates (so it works whether the client used a cookie or a managed-OAuth bearer token). It's gateway-wide so routes needn't repeat it. Two traps behind the restrictions: a policy aimed at a non-existent gateway *validates cleanly and protects nothing*, so init refuses configs with their own top-level `gateways:`/`policies:` when these options are set; and `--validate-only` fetches the JWKS, so a mistyped team hostname fails at start. This add-on doesn't run `cloudflared`; DOCS.md recommends pointing the tunnel at the add-on's hostname and leaving the port unpublished so the LAN can't bypass Access. With neither option set, init logs a warning that the gateway is unauthenticated.
- **No ingress**: MCP clients authenticate with OAuth, which doesn't work through HA ingress. `3000/tcp` is declared but unmapped by default.
- **`extra_config_path`**: an additional YAML file, relative to `/config` (a git-managed checkout), merged in after `agentgateway_config`. agentgateway has no native include, so `agentgateway.sh` appends it and refuses to start if the two files share a top-level key (`binds`, `targets`, `policies`, ...) — the same restriction the Cloudflare Access block already enforced on itself, generalized.
- **Known issues**: CI builds the image for both architectures on the trixie base (including the `agentgateway --version` step), which confirms the `v1.8.1` image is multi-arch and runs on that base, but it has not been *run* on a Supervisor. The binary behaviour (federation, JWT validation, per-target `file:` credentials with live rotation, tool deny, `--validate-only`) was tested against a source build of upstream `8e37da1` using a stub MCP backend, and the init script against stubbed `bashio`. Unverified: validation of real Cloudflare Access tokens (tested with self-signed ones and a local JWKS; the Access JWKS URL, issuer and header are as documented by Cloudflare, not observed), and a real backend device.

### cloudprober (`cloudprober/`)

- **Version**: 0.14.7, tracking upstream Cloudprober releases (`FROM ghcr.io/cloudprober/cloudprober:v0.14.7 AS cloudprober-source` is a literal tag so Dependabot can bump it; bump `config.yaml` `version` in the same PR). The add-on is built from upstream releases only, never feature-branch builds. Binary is a static Go binary at `/cloudprober` in the upstream image, copied to `/usr/bin/cloudprober`.
- **Base image**: `ghcr.io/home-assistant/{arch}-base-debian:bookworm`, s6-overlay.
- **Configuration**: `cloudprober_config` (native textproto, used verbatim) plus `extra_config_path`, a file/glob relative to `/homeassistant` (mapped `homeassistant_config:ro`) so extra probes can be git-managed. `rootfs/etc/cont-init.d/cloudprober.sh` writes `/data/cloudprober/cloudprober.cfg` and appends an `include "<relative path>"` line: Cloudprober's `include` resolves paths relative to the including file via `filepath.Join`, so an absolute `/homeassistant/...` path can't be used and the relative path is computed with `realpath --relative-to`. Includes are textual, so the extra file must be textproto. Init fails fast if the path escapes `/homeassistant` or matches nothing. After generating, init runs `cloudprober --config_file … -configtest` (the flag is spelled `-configtest` in v0.14.7; it exits non-zero on error) and fails fast with its output. HA has no on-save hook for add-ons, so this runs on every start, not on save. No config reload — restart the add-on after a `git pull`.
- **`env_vars`**: list of `{name, value}` (schema `match(^[A-Za-z_][A-Za-z0-9_]*$)` for names) for user-defined environment variables, e.g. `CLOUDPROBER_ADDITIONAL_LABELS`. The init script writes each to `/var/run/s6/container_environment/<name>` (picked up by the `with-contenv` run script, same pattern as the other add-ons) and also exports it so the `-configtest` run sees `**$VAR**` substitutions. The list is read with `jq` straight from `/data/options.json`, **not** `bashio::config`: for a list, `bashio::config` prints the elements one after another (`.env_vars[]`) rather than the list, so a list of objects arrives as a stream of objects and `jq '.[]'` over that walks each object's *values*, which fed the bare variable name to the next `jq` (`parse error: Invalid numeric literal`, add-on failed to start). Scalars are fine with `bashio::config`; use the options file for any list or object option. Reserved names (`CLOUDPROBER_PORT`, tokens, `PATH`, `LD_*`, `S6_*`) fail init; only names are logged. `grpc_enabled` overrides a user `CLOUDPROBER_GRPC_PORT`.
- **Ingress**: port 9313 (status page); `CLOUDPROBER_PORT=9313` set in the run script.
- **gRPC / extra ports**: two distinct things in v0.14.7. (1) The *default gRPC server* (Cloudprober's own API) only starts when `grpc_port` (config, takes precedence) or `CLOUDPROBER_GRPC_PORT` is set — there is no built-in default; `grpc_enabled` (default false) makes the run script export `CLOUDPROBER_GRPC_PORT=9314`. (2) The *built-in servers* (`server { type: HTTP|GRPC|UDP }`) are enabled purely by the user's config and bind their own ports (HTTP default 3141, GRPC default 3142, UDP port required, no default). HA `ports` are static, so `config.yaml` pre-declares `9314/tcp`, `3141/tcp`, `3142/tcp` (all unmapped by default); other ports work inside the HA network but can't be published (init warns for a non-9314 `grpc_port`). No UDP port is declared. The config version stays 0.14.7 (tied to the binary).
- **Known issues**: best-effort initial port — not build- or run-verified (no Docker daemon available when authoring it). Unverified: whether the status page's links work under the ingress path prefix, and ICMP `PING` probes may need privileges the add-on doesn't request. The init script was exercised against stubbed `bashio` only.

### omnifocus-sync-mcp (`omnifocus-sync-mcp/`)

- **Purpose**: HTTP interface to [`rosskukulinski/omnifocus-sync-mcp`](https://github.com/rosskukulinski/omnifocus-sync-mcp), a headless MCP server that reads/writes OmniFocus tasks by talking to Omni Sync Server directly over WebDAV (client-side end-to-end decryption) — no Mac or OmniFocus app needed, only Omni Sync Server credentials.
- **Version**: 0.4.1 — this add-on's own version, independent of upstream (upstream still has no tagged releases; its `package.json` is still `0.1.0`). Supervisor caches locally-built add-on images by this `version`, so bump it on every change to this add-on's own files (Dockerfile, rootfs, `OMNIFOCUS_SYNC_MCP_REF`) even when upstream hasn't moved, or Supervisor can silently reuse a stale cached build.
- **Base image**: `ghcr.io/home-assistant/{arch}-base-debian:bookworm`, s6-overlay. Upstream ships no Dockerfile — the build clones its source at the commit pinned in `build.yaml`'s `OMNIFOCUS_SYNC_MCP_REF` (a SHA, not a moving branch ref — see that file for how to update it) in a `node:20-bookworm-slim` builder stage, runs `npm run build`, then copies `dist/`/`node_modules`/`package.json` onto the HA base, which itself gets a NodeSource Node.js 20 runtime installed via `apt` (not present on the HA base image) alongside `supergateway`. `curl` must stay installed after that (see Dockerfile comment) — bashio needs it for every Supervisor API call.
- **Transport bridge**: upstream only implements MCP's stdio transport; `supergateway` (`npm install -g supergateway`) wraps `node dist/index.js` and re-exposes it as streamable HTTP on `127.0.0.1:8643/mcp` (loopback-only — see `rootfs/etc/s6-overlay/s6-rc.d/omnifocus-sync-mcp/run`), since `supergateway` has no incoming-request auth of its own.
- **Auth proxy**: a second s6 service, `omnifocus-sync-mcp-auth-proxy` (`rootfs/etc/s6-overlay/s6-rc.d/omnifocus-sync-mcp-auth-proxy/run` + `rootfs/opt/auth-proxy/auth-proxy.mjs`), is the actual public/ingress-facing listener on `:8642` (bind address configurable — see `listen_address` below) — both the ingress panel and direct network MCP clients hit it. It's a small Node script (`http-proxy`, installed via `npm install --prefix /opt/auth-proxy` in the Dockerfile) that enforces `auth_mode` (`bearer`, static-token check via `crypto.timingSafeEqual`; `oauth2_introspection`, RFC 7662 token introspection against `oauth2_introspection_url`; or `none`) and only then forwards to `supergateway` on `127.0.0.1:8643`.
- **Configuration**: `sync_username`/`sync_password` (required, map to `OMNIFOCUS_SYNC_USERNAME`/`OMNIFOCUS_SYNC_PASSWORD`) plus optional `encryption_passphrase`, `sync_url`, `database`, `client_name`, and a `read_only` toggle (`OMNIFOCUS_READ_ONLY=1`) — one-to-one with upstream's own env vars (see its `.env.example`). Sync client state persists at `/data/omnifocus-sync-mcp/client.json`, under the add-on's own `/data` so no `/config` or `/share` mapping is needed. `auth_mode` (default `bearer`), `bearer_token`, `oauth2_introspection_url`, and `oauth2_introspection_auth_header` configure the auth proxy above; both `run` scripts fail fast (`bashio::exit.nok`) if a mode's required option is missing. `listen_address` (default `0.0.0.0`, plumbed to the auth proxy as `LISTEN_HOST`) controls which address the `:8642` proxy binds to *inside the container*; in practice only `0.0.0.0` (default) and `127.0.0.1` (breaks the HA ingress panel, which connects over the container's internal Docker network address, never loopback) actually work. **A host-owned LAN address (e.g. `192.168.1.3`) always fails with `EADDRNOTAVAIL`**: this add-on doesn't declare `host_network: true`, so the container's network namespace never owns any address the Supervisor host itself owns — only its own interfaces/bridge address exist inside it. `server.on('error', ...)` in `auth-proxy.mjs` catches this and logs that explanation (plus generic listen errors) instead of an unhandled-exception stack trace. `parseListenHost()` also accepts (and warns then discards the port from) a `host:port`/`[ipv6]:port` value, since the internal container port is fixed at `8642` by `config.yaml` and can't actually be changed here — passing an unparsed `"ip:port"` string straight to `server.listen()` previously crash-looped with `getaddrinfo ENOTFOUND`; use this add-on's Network settings in HA to remap the external/host port instead. Real host-LAN-IP binding would require adding `host_network: true` to `config.yaml` — a bigger, opt-in architectural change (loses the container's network isolation, changes port-mapping semantics) not currently implemented; flagged to the user rather than silently added.
- **Known issues**: this is a best-effort initial port — it has not been build- or run-verified against a live Supervisor install (no Docker daemon was available when authoring it), and the auth proxy's behavior through the HA ingress path prefix is unconfirmed; if ingress doesn't work, try connecting an MCP client directly to `:8642/mcp` (with `auth_mode` credentials) first to narrow down the issue.

### myfitnesspal-mcp (`myfitnesspal-mcp/`)

- **Purpose**: packages [`delize/myfitness-mcp`](https://github.com/delize/myfitness-mcp), a Python (FastMCP) MCP server exposing MyFitnessPal's food diary, foods, exercises, measurements, goals, water and reports as tools.
- **Version**: 1.4.0, tracking upstream release tags one-to-one — bump `config.yaml`'s `version`, `build.yaml`'s `MYFITNESSPAL_MCP_VERSION`, *and* the Dockerfile's `ARG MYFITNESSPAL_MCP_VERSION` default together (this repo's CI `build.yml` only passes `BUILD_FROM`/`BUILD_VERSION`, not `build.yaml` args, so CI builds use the Dockerfile default).
- **Base image**: `ghcr.io/home-assistant/{arch}-base-debian:bookworm`, s6-overlay. Upstream's own image is `python:3.13-slim`, so instead a builder stage on the same HA base `pip install`s upstream's git tag into `/opt/myfitnesspal-mcp/venv` with bookworm's Python 3.11 (upstream requires `>=3.11`), and the venv is copied into the final stage (same interpreter path in both).
- **Transport/auth**: upstream natively speaks streamable HTTP and implements its own OAuth 2.1 passcode flow, so — unlike omnifocus-sync-mcp — no `supergateway` or auth proxy is needed; the run script just maps add-on options onto upstream's `MCP_*`/`MFP_*` env vars and listens on `0.0.0.0:8000` (`/mcp`). No ingress (no web UI, and remote MCP clients can't authenticate through HA's ingress proxy); port 8000 is unmapped by default.
- **MyFitnessPal auth**: cookie-based only (MFP login is captcha-protected). `firefox_profile_dir` (a dir containing `cookies.sqlite`, under `/share`), `cookies_file` (JSON, under `/share` or the add-on config dir at `/config`), or `cookies_json` (inline JSON, written to `/data/myfitnesspal-mcp/cookies.json` with mode 0600 and deleted on every start when unused). Upstream hot-reloads the file sources on mtime change.
- **Known issues**: smoke-tested outside Docker (upstream v1.3.0 on Python 3.11 with the env the run script sets; run script exercised against stubbed bashio), but the image itself hasn't been built — GHCR base image pulls were blocked in the authoring environment. OAuth tokens are in-memory upstream, so they don't survive add-on restarts.

---

## Dependency Updates

`.github/dependabot.yml` opens weekly PRs for GitHub Actions and for literal `FROM` image tags in add-on Dockerfiles (alloy, cloudprober, ntfy, vector, plus the omnifocus node builder). Dependabot cannot resolve tags built from an `ARG`, so keep the alloy/cloudprober/ntfy/vector upstream tags literal. Versions fetched by `ARG` (calibre-web-automated, myfitnesspal-mcp, omnifocus-sync-mcp) are bumped by hand. Always bump the add-on's `config.yaml` `version` in the same PR as a Dependabot Dockerfile bump.

## Workflow

- Always use the `github-pr` agent when creating PRs for this repo.
- Always use the `lint-test` agent before committing.
- Always use the `spell-check` agent before committing.
- Include the original prompt as a markdown code block in PR descriptions.
