#!/usr/bin/with-contenv bashio
# shellcheck shell=bash
# ==============================================================================
# Grafana Alloy add-on initialization
# Generates alloy.river config from add-on options before the service starts
# ==============================================================================

declare log_level
declare collect_prometheus
declare collect_logs
declare prometheus_scrape_interval
declare loki_url
declare remote_write_url
declare remote_write_username
declare remote_write_password
declare alloy_config
declare extra_config_path
declare stability_level
declare google_credentials_path
declare ha_token

# Alloy natively loads every *.alloy file in a directory as one combined
# config (component names must be unique across them), so the add-on's own
# generated/custom config and extra_config_path's file(s) are staged here
# together and Alloy does the merge itself — no custom merge step needed.
ALLOY_CONFIG_DIR="/etc/alloy/config.d"
ALLOY_GENERATED_PATH="${ALLOY_CONFIG_DIR}/00-addon-generated.alloy"
HA_CONFIG_ROOT="/config"

# ---------------------------------------------------------------------------
# Read configuration from Home Assistant add-on options
# ---------------------------------------------------------------------------
log_level=$(bashio::config 'log_level')
collect_prometheus=$(bashio::config 'collect_prometheus')
collect_logs=$(bashio::config 'collect_logs')
prometheus_scrape_interval=$(bashio::config 'prometheus_scrape_interval')
loki_url=$(bashio::config 'loki_url')
remote_write_url=$(bashio::config 'remote_write_url')
remote_write_username=$(bashio::config 'remote_write_username')
remote_write_password=$(bashio::config 'remote_write_password')
alloy_config=$(bashio::config 'alloy_config')
extra_config_path=""
bashio::config.has_value 'extra_config_path' && extra_config_path=$(bashio::config 'extra_config_path')
stability_level=$(bashio::config 'stability_level')
google_credentials_path=""
bashio::config.has_value 'google_credentials_path' && google_credentials_path=$(bashio::config 'google_credentials_path')

# Clear any files left over from a previous start (e.g. extra_config_path was
# removed, or pointed at different files).
rm -rf "${ALLOY_CONFIG_DIR}"
mkdir -p "${ALLOY_CONFIG_DIR}"

# The Supervisor long-lived token is available via env; use it to authenticate
# against the Home Assistant Prometheus endpoint.
ha_token="${SUPERVISOR_TOKEN}"

# ---------------------------------------------------------------------------
# Validate options
# ---------------------------------------------------------------------------
if ! bashio::var.true "${collect_prometheus}" && ! bashio::var.true "${collect_logs}"; then
    if ! bashio::var.has_value "${alloy_config}" && ! bashio::var.has_value "${extra_config_path}"; then
        bashio::log.fatal "At least one of collect_prometheus or collect_logs must be enabled, or a custom alloy_config or an extra_config_path must be provided"
        bashio::exit.nok
    fi
fi

if bashio::var.true "${collect_logs}" && ! bashio::var.has_value "${loki_url}"; then
    bashio::log.fatal "collect_logs is enabled but loki_url is not configured"
    bashio::exit.nok
fi

if bashio::var.true "${collect_prometheus}" && ! bashio::var.has_value "${remote_write_url}"; then
    bashio::log.warning "collect_prometheus is enabled but remote_write_url is not set — metrics will be scraped but not forwarded"
fi

# ---------------------------------------------------------------------------
# Generate Alloy River configuration
# ---------------------------------------------------------------------------
bashio::log.info "Generating Alloy configuration..."

if bashio::var.has_value "${alloy_config}"; then
    # User supplied a fully custom config — write it verbatim
    printf '%s\n' "${alloy_config}" > "${ALLOY_GENERATED_PATH}"
    bashio::log.info "Using custom alloy_config"
else
    {
        # ------------------------------------------------------------------
        # Prometheus collection: scrape HA's built-in Prometheus endpoint
        # ------------------------------------------------------------------
        if bashio::var.true "${collect_prometheus}"; then
            cat <<PROMETHEUS_BLOCK
// Scrape Home Assistant Prometheus metrics via the Supervisor proxy
prometheus.scrape "home_assistant" {
  targets = [{"__address__" = "supervisor", "__scheme__" = "http"}]
  metrics_path = "/core/api/prometheus"
  scrape_interval = "${prometheus_scrape_interval}"
  authorization {
    type        = "Bearer"
    credentials = "${ha_token}"
  }
  forward_to = [prometheus.relabel.ha_metrics.receiver]
}

// Add a static label to identify the source
prometheus.relabel "ha_metrics" {
  rule {
    target_label = "job"
    replacement  = "home_assistant"
  }
  forward_to = [${remote_write_url:+prometheus.remote_write.default.receiver}]
}

PROMETHEUS_BLOCK

            if bashio::var.has_value "${remote_write_url}"; then
                cat <<REMOTE_WRITE_BLOCK
prometheus.remote_write "default" {
  endpoint {
    url = "${remote_write_url}"
REMOTE_WRITE_BLOCK

                if bashio::var.has_value "${remote_write_username}"; then
                    cat <<AUTH_BLOCK
    basic_auth {
      username = "${remote_write_username}"
      password = "${remote_write_password}"
    }
AUTH_BLOCK
                fi

                cat <<REMOTE_WRITE_END
  }
}

REMOTE_WRITE_END
            fi
        fi

        # ------------------------------------------------------------------
        # Log collection: tail Home Assistant log and forward to Loki
        # ------------------------------------------------------------------
        if bashio::var.true "${collect_logs}"; then
            cat <<LOGS_BLOCK
// Tail the Home Assistant log file
local.file_match "ha_logs" {
  path_targets = [{"__path__" = "/config/home-assistant.log"}]
}

loki.source.file "ha_logs" {
  targets    = local.file_match.ha_logs.targets
  forward_to = [loki.process.ha_logs.receiver]
}

// Add static labels before forwarding
loki.process "ha_logs" {
  stage.static_labels {
    values = {
      job  = "home_assistant",
      host = "homeassistant",
    }
  }
  forward_to = [loki.write.default.receiver]
}

loki.write "default" {
  endpoint {
    url = "${loki_url}"
  }
}

LOGS_BLOCK
        fi

    } > "${ALLOY_GENERATED_PATH}"
fi

bashio::log.info "Alloy configuration written to ${ALLOY_GENERATED_PATH}"
bashio::log.info "Collect Prometheus: ${collect_prometheus}"
bashio::log.info "Collect logs: ${collect_logs}"
bashio::log.info "Log level: ${log_level}"

# ---------------------------------------------------------------------------
# extra_config_path: stage a git-managed .alloy file (or directory of them)
# alongside the generated config, so `alloy run` merges both natively.
# ---------------------------------------------------------------------------
if bashio::var.has_value "${extra_config_path}"; then
    extra_config_path="${extra_config_path#"${HA_CONFIG_ROOT}"/}"
    extra_config_path="${extra_config_path#/}"

    resolved=$(realpath -m "${HA_CONFIG_ROOT}/${extra_config_path}")
    case "${resolved}" in
        "${HA_CONFIG_ROOT}"/*) ;;
        *)
            bashio::log.fatal "extra_config_path must be inside ${HA_CONFIG_ROOT} (resolved to ${resolved})."
            bashio::exit.nok
            ;;
    esac

    staged=0
    if [ -d "${resolved}" ]; then
        while IFS= read -r -d '' f; do
            cp "${f}" "${ALLOY_CONFIG_DIR}/extra-$(basename "${f}")"
            staged=$((staged + 1))
        done < <(find "${resolved}" -maxdepth 1 -type f -name '*.alloy' -print0)
    elif [ -f "${resolved}" ]; then
        cp "${resolved}" "${ALLOY_CONFIG_DIR}/extra-$(basename "${resolved}")"
        staged=1
    fi

    if [ "${staged}" -eq 0 ]; then
        bashio::log.fatal "extra_config_path matched no .alloy files: ${resolved}"
        bashio::log.fatal "Check the path is relative to ${HA_CONFIG_ROOT} and the file(s) exist (e.g. after a git pull)."
        bashio::exit.nok
    fi
    bashio::log.info "Merged ${staged} extra .alloy file(s) from ${resolved}"
fi

# ---------------------------------------------------------------------------
# google_credentials_path: a credentials file for Google Application Default
# Credentials (otelcol.auth.google, gcp components). Resolved inside /config
# like extra_config_path, and never logged.
# ---------------------------------------------------------------------------
# Clear a value left in the container environment by an earlier start.
rm -f /var/run/s6/container_environment/GOOGLE_APPLICATION_CREDENTIALS
if bashio::var.has_value "${google_credentials_path}"; then
    google_credentials_path="${google_credentials_path#"${HA_CONFIG_ROOT}"/}"
    google_credentials_path="${google_credentials_path#/}"

    resolved=$(realpath -m "${HA_CONFIG_ROOT}/${google_credentials_path}")
    case "${resolved}" in
        "${HA_CONFIG_ROOT}"/*) ;;
        *)
            bashio::log.fatal "google_credentials_path must be inside ${HA_CONFIG_ROOT} (resolved to ${resolved})."
            bashio::exit.nok
            ;;
    esac

    if [ ! -f "${resolved}" ]; then
        bashio::log.fatal "google_credentials_path does not exist: ${resolved}"
        bashio::exit.nok
    fi
    printf '%s' "${resolved}" > /var/run/s6/container_environment/GOOGLE_APPLICATION_CREDENTIALS
    bashio::log.info "Google credentials file: ${resolved}"
fi

# A component above the configured stability level is refused by Alloy, so say
# what level is in force instead of leaving the cause to the Alloy error.
bashio::log.info "Stability level: ${stability_level}"

# Export log level and stability level for the s6 service
printf '%s' "${log_level}" > /var/run/s6/container_environment/ALLOY_LOG_LEVEL
printf '%s' "${stability_level}" > /var/run/s6/container_environment/ALLOY_STABILITY_LEVEL
