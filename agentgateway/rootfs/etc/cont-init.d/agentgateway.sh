#!/usr/bin/with-contenv bashio
# shellcheck shell=bash
# ==============================================================================
# agentgateway add-on initialization
#
#   agentgateway_config  Native agentgateway YAML, used verbatim. Validate it
#                        against https://agentgateway.dev/schema/config.
#   secrets              List of {name, value}. Each value is written to
#                        /data/secrets/<name> (mode 0600, no trailing newline)
#                        so the config can reference it as `file:` instead of
#                        embedding the secret, e.g. a JetKVM API token:
#                          backendAuth:
#                            key:
#                              file: /data/secrets/jetkvm_ctrl_1
#                        agentgateway reloads file references on change.
#
# Also keeps a persistent session key (SESSION_KEY) so MCP sessions survive a
# restart. The list option is read with jq straight from /data/options.json
# because bashio::config prints list elements one after another.
# ==============================================================================

declare config
declare name
declare value

DATA_DIR="/data/agentgateway"
SECRETS_DIR="/data/secrets"
CONFIG_PATH="${DATA_DIR}/config.yaml"
KEY_PATH="${DATA_DIR}/session.key"

mkdir -p "${DATA_DIR}" "${SECRETS_DIR}"
chmod 700 "${SECRETS_DIR}"

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------
config=$(bashio::config 'agentgateway_config')
if [ -z "${config}" ]; then
    bashio::log.fatal "agentgateway_config is empty. See the add-on documentation for an example."
    bashio::exit.nok
fi
printf '%s\n' "${config}" > "${CONFIG_PATH}"

# ---------------------------------------------------------------------------
# Secrets: replace the directory contents so removed options don't linger
# ---------------------------------------------------------------------------
find "${SECRETS_DIR}" -mindepth 1 -maxdepth 1 -type f -delete

while IFS= read -r name; do
    [ -z "${name}" ] && continue
    value=$(jq -r --arg n "${name}" '.secrets[] | select(.name == $n) | .value' /data/options.json)
    (umask 077 && printf '%s' "${value}" > "${SECRETS_DIR}/${name}")
    bashio::log.info "Wrote secret '${name}'"
done < <(jq -r '.secrets[]?.name' /data/options.json)

# ---------------------------------------------------------------------------
# Session key (AES-256-GCM, 64 hex characters), generated once
# ---------------------------------------------------------------------------
if [ ! -s "${KEY_PATH}" ]; then
    (umask 077 && openssl rand -hex 32 > "${KEY_PATH}")
    bashio::log.info "Generated a new session key"
fi

# ---------------------------------------------------------------------------
# Fail fast on a bad config, with the gateway's own error message
# ---------------------------------------------------------------------------
if ! output=$(IPV6_ENABLED=false SESSION_KEY="$(cat "${KEY_PATH}")" \
        agentgateway --file "${CONFIG_PATH}" --validate-only 2>&1); then
    bashio::log.fatal "agentgateway_config failed validation:"
    bashio::log.fatal "${output}"
    bashio::exit.nok
fi
bashio::log.info "agentgateway_config is valid"
