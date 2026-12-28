#!/usr/bin/with-contenv bashio
# shellcheck shell=bash
# ==============================================================================
# agentgateway add-on initialization
#
#   agentgateway_config  Native agentgateway YAML, used verbatim. Validate it
#                        against https://agentgateway.dev/schema/config.
#   extra_config_path    An additional YAML file, relative to /config (e.g. a
#                        git-managed checkout), whose top-level keys are
#                        appended after agentgateway_config's own. agentgateway
#                        has no native multi-file/include support, so this is
#                        a textual merge: it's refused if either file defines
#                        the same top-level key, since YAML would otherwise
#                        let one silently win.
#   secrets              List of {name, value}. Each value is written to
#                        /data/secrets/<name> (mode 0600, no trailing newline)
#                        so the config can reference it as `file:` instead of
#                        embedding the secret, e.g. a backend's API token:
#                          backendAuth:
#                            key:
#                              file: /data/secrets/service_a_token
#                        agentgateway reloads file references on change.
#
#   cloudflare_access_team_hostname + cloudflare_access_aud
#                        Both set: append a gateway-wide jwtAuth policy that
#                        accepts only requests carrying a valid Cloudflare
#                        Access JWT (Cf-Access-Jwt-Assertion header), checked
#                        against the team's published keys. Applies to every
#                        route, so a config doesn't repeat it per route.
#
# Also keeps a persistent session key (SESSION_KEY) so MCP sessions survive a
# restart. The list option is read with jq straight from /data/options.json
# because bashio::config prints list elements one after another.
# ==============================================================================

declare config
declare extra_config_path
declare name
declare value
declare cf_team
declare cf_aud

DATA_DIR="/data/agentgateway"
SECRETS_DIR="/data/secrets"
CONFIG_PATH="${DATA_DIR}/config.yaml"
KEY_PATH="${DATA_DIR}/session.key"
HA_CONFIG_ROOT="/config"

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
# extra_config_path: merge in a second, git-managed YAML file. agentgateway
# has no native include, so this is a plain textual append; refuse on any
# top-level key both files define, since YAML would otherwise just let the
# later one win silently.
# ---------------------------------------------------------------------------
extra_config_path=""
bashio::config.has_value 'extra_config_path' && extra_config_path=$(bashio::config 'extra_config_path')

if bashio::var.has_value "${extra_config_path}"; then
    # Accept both "extra.yaml" and "/config/extra.yaml"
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
    if [ ! -f "${resolved}" ]; then
        bashio::log.fatal "extra_config_path does not exist: ${resolved}"
        bashio::exit.nok
    fi

    base_keys=$(grep -oE '^[A-Za-z_][A-Za-z0-9_-]*:' "${CONFIG_PATH}" | sort -u)
    extra_keys=$(grep -oE '^[A-Za-z_][A-Za-z0-9_-]*:' "${resolved}" | sort -u)
    dup_keys=$(comm -12 <(printf '%s\n' "${base_keys}") <(printf '%s\n' "${extra_keys}"))
    if [ -n "${dup_keys}" ]; then
        bashio::log.fatal "extra_config_path (${resolved}) redefines top-level key(s) already in agentgateway_config: $(printf '%s' "${dup_keys}" | tr '\n' ' ')"
        bashio::exit.nok
    fi

    {
        printf '\n# --- included from %s (extra_config_path) ---\n' "${resolved}"
        cat "${resolved}"
    } >> "${CONFIG_PATH}"
    bashio::log.info "Merged extra config from ${resolved}"
fi

# ---------------------------------------------------------------------------
# Cloudflare Access: gateway-wide JWT validation
# ---------------------------------------------------------------------------
cf_team=""
cf_aud=""
bashio::config.has_value 'cloudflare_access_team_hostname' && cf_team=$(bashio::config 'cloudflare_access_team_hostname')
bashio::config.has_value 'cloudflare_access_aud' && cf_aud=$(bashio::config 'cloudflare_access_aud')

if [ -n "${cf_team}${cf_aud}" ]; then
    if [ -z "${cf_team}" ] || [ -z "${cf_aud}" ]; then
        bashio::log.fatal "Set both cloudflare_access_team_hostname and cloudflare_access_aud, or neither."
        bashio::exit.nok
    fi
    cf_team="${cf_team#https://}"
    cf_team="${cf_team%/}"
    if ! [[ "${cf_team}" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?\.[A-Za-z]+$ ]]; then
        bashio::log.fatal "cloudflare_access_team_hostname must be a bare hostname such as your-team.cloudflareaccess.com."
        bashio::exit.nok
    fi
    if ! [[ "${cf_aud}" =~ ^[A-Za-z0-9]+$ ]]; then
        bashio::log.fatal "cloudflare_access_aud must be the Application Audience (AUD) tag: letters and digits only."
        bashio::exit.nok
    fi
    # The generated policy targets the gateway named default/default, which is
    # what a `binds:` or `mcp:` config produces. A policy aimed at a gateway
    # that doesn't exist still validates, and would leave every route open, so
    # refuse configs that define their own gateways or top-level policies.
    if grep -Eq '^(gateways|policies):' "${CONFIG_PATH}"; then
        bashio::log.fatal "agentgateway_config defines top-level gateways: or policies:, which can't be combined with the Cloudflare Access options. Remove them, or leave the cloudflare_access_* options empty and configure jwtAuth yourself."
        bashio::exit.nok
    fi
    cat >> "${CONFIG_PATH}" <<EOF

# --- generated by the add-on from the cloudflare_access_* options ---
policies:
- name:
    name: cloudflare-access
    namespace: default
  target:
    gateway:
      gatewayName: default
      gatewayNamespace: default
  policy:
    jwtAuth:
      mode: strict
      # Keep the validated token on the request: backends such as the Obsidian
      # add-on authenticate on Cf-Access-Jwt-Assertion themselves.
      preserveToken: true
      issuer: https://${cf_team}
      audiences:
      - ${cf_aud}
      jwks:
        url: https://${cf_team}/cdn-cgi/access/certs
      location:
        header:
          name: cf-access-jwt-assertion
EOF
    bashio::log.info "Requiring a Cloudflare Access JWT from ${cf_team} on every route"
else
    bashio::log.warning "No cloudflare_access_* options set. Unless agentgateway_config configures its own authentication, every tool is served to anyone who can reach the gateway's port."
fi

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
