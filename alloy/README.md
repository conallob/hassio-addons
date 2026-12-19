# Grafana Alloy — Home Assistant Add-on

[Grafana Alloy](https://grafana.com/oss/alloy-opentelemetry-collector/) is an
OpenTelemetry-compatible observability collector. This add-on can:

- **Scrape Home Assistant Prometheus metrics** and remote-write them to Grafana
  Cloud, Mimir, Prometheus, or any compatible endpoint.
- **Forward Home Assistant logs** to Loki or any Loki-compatible endpoint.
- Run **both simultaneously**, or accept a **fully custom Alloy River config**
  for advanced pipelines.

## Installation

1. Add `https://github.com/conallob/hassio-addons` to your add-on store.
2. Install **Grafana Alloy**.
3. Configure the options below and start the add-on.

## Configuration

### Scrape Home Assistant Prometheus metrics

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

### Forward Home Assistant logs to Loki

```yaml
collect_logs: true
loki_url: "https://logs-prod-xx.grafana.net/loki/api/v1/push"
```

### Both at once

```yaml
collect_prometheus: true
collect_logs: true
remote_write_url: "https://prometheus-prod-xx.grafana.net/api/prom/push"
remote_write_username: "<user>"
remote_write_password: "<key>"
loki_url: "https://logs-prod-xx.grafana.net/loki/api/v1/push"
```

### Custom Alloy River config

Set `alloy_config` to a full [Alloy River](https://grafana.com/docs/alloy/)
configuration string. When set, all other collection options are ignored.

### Extra git-managed config file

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

### Components above general availability

Alloy refuses to load a component that is below its stability level, so a config using, for example, `otelcol.auth.google` (public-preview) needs `stability_level: public-preview`. The add-on log prints the level in force.

### Google Cloud credentials

Set `google_credentials_path` to a credentials file under `/config` (for example `alloy/gcp/credentials.json`, kept out of git) and Google Application Default Credentials find it: `otelcol.auth.google` and the other Google components need no extra setting. The add-on refuses to start if the path is outside `/config` or the file is missing, and never prints the file's contents. With only `extra_config_path` set, `collect_prometheus` and `collect_logs` can both be `false`; Alloy then runs just your files.

## Options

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

## Ports

| Port | Purpose |
|------|---------|
| 12345 | Alloy HTTP UI and API |

## Prerequisites

- For Prometheus metrics: enable the [Prometheus integration](https://www.home-assistant.io/integrations/prometheus/) in Home Assistant.
- For log forwarding: a running Loki instance (local or Grafana Cloud).

## More information

- [Grafana Alloy documentation](https://grafana.com/docs/alloy/)
- [Alloy River config reference](https://grafana.com/docs/alloy/latest/reference/)
