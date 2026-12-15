ARG BUILD_FROM

# Stage 1: Pull the Vector binary from the official image
FROM timberio/vector:0.62.0-debian AS vector-source

# Stage 2: Build the add-on image on the HA Debian base (includes s6-overlay)
FROM ${BUILD_FROM}

# Labels
LABEL \
    io.hass.name="Vector" \
    io.hass.description="High-performance observability data pipeline" \
    io.hass.type="addon" \
    io.hass.version="${BUILD_VERSION}" \
    maintainer="Conall O'Brien <conall@conall.net>"

# Install jq for parsing Home Assistant options, and systemd for journalctl,
# which Vector's journald source runs to read other add-ons' logs
RUN apt-get update \
    && apt-get install -y --no-install-recommends jq systemd \
    && rm -rf /var/lib/apt/lists/*

# Copy Vector binary from the official image
COPY --from=vector-source /usr/bin/vector /usr/bin/vector

# Copy add-on rootfs (s6 services, init scripts, config template)
COPY rootfs /

# Create required directories
RUN mkdir -p /config/vector /data /etc/vector

# Set script permissions
RUN chmod a+x /etc/cont-init.d/*.sh \
    && chmod a+x /etc/s6-overlay/s6-rc.d/*/run

EXPOSE 8686
