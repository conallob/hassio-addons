ARG BUILD_FROM

# Stage 1: Pull the agentgateway binary from the official image. The tag is
# literal so Dependabot can bump it (bump config.yaml `version` alongside).
FROM ghcr.io/agentgateway/agentgateway:v1.8.1 AS agentgateway-source

# Stage 2: Build the add-on image on the HA Debian base (includes s6-overlay).
# trixie, not bookworm: the upstream binary is built on a trixie toolchain, so
# its glibc requirement is newer than bookworm provides.
FROM ${BUILD_FROM}

LABEL \
    io.hass.name="agentgateway" \
    io.hass.description="MCP gateway with OAuth, per-backend credentials and per-tool policy" \
    io.hass.type="addon" \
    io.hass.version="${BUILD_VERSION}" \
    maintainer="Conall O'Brien <conall@conall.net>"

# jq reads list options from /data/options.json; openssl generates the
# session key; ca-certificates for HTTPS backends and JWKS fetches.
RUN apt-get update \
    && apt-get install -y --no-install-recommends jq openssl ca-certificates \
    && rm -rf /var/lib/apt/lists/*

COPY --from=agentgateway-source /app/agentgateway /usr/bin/agentgateway

# Fail the build here, not at runtime, if the binary can't run on this base
# (e.g. glibc too old).
RUN agentgateway --version

COPY rootfs /

RUN chmod a+x /etc/cont-init.d/*.sh \
    && chmod a+x /etc/s6-overlay/s6-rc.d/*/run
