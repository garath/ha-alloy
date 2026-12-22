FROM grafana/alloy:v1.23.0@sha256:b209f37fad4426ba7ce4bc9911a5b4db3d369502543558845c7d3699fd48fb74

# The Supervisor no longer passes BUILD_FROM (since 2026.04.0), so the base
# image is fixed above. Dependabot updates its tag and digest together.
ARG BUILD_ARCH
ARG BUILD_VERSION

USER root

# jq reads /data/options.json in the start script. It and the base image's
# Ubuntu packages come from the Ubuntu archive and are refreshed every time
# the image is rebuilt (see "Updates" in README.md).
RUN apt-get update \
    && apt-get -y upgrade \
    && apt-get install -y --no-install-recommends jq \
    && rm -rf /var/lib/apt/lists/*

COPY rootfs /
# A dedicated copy of setpriv is the only way into Alloy's AppArmor child
# profile: entering it sets no_new_privs, which forbids profile changes, so
# the change must happen first (see ha-alloy-start and apparmor.txt).
RUN chmod 0755 /usr/local/bin/ha-alloy-start \
    && chmod 0644 /etc/ha-alloy/*.alloy \
    && install -D -m 0755 /usr/bin/setpriv /usr/local/libexec/ha-alloy/enter-alloy

LABEL \
    io.hass.type="app" \
    io.hass.version="${BUILD_VERSION}" \
    io.hass.arch="${BUILD_ARCH}" \
    org.opencontainers.image.source="https://github.com/garath/ha-alloy" \
    org.opencontainers.image.description="Grafana Alloy app for Home Assistant OS" \
    org.opencontainers.image.licenses="MIT"

ENTRYPOINT ["/usr/local/bin/ha-alloy-start"]
CMD []
