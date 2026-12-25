# rclone-mounter — hardened read-only FUSE cloud-mount wrapper
# Supports MEGA, S3/S4-compatible object storage, and Teldrive WebDAV remotes.
#
# Design:
#   * pinned Alpine base + pinned rclone release (no :latest)
#   * clean `fusermount3 -uz` teardown on SIGTERM/SIGINT
#   * mountpoint readiness healthcheck (mountpoint -q)
#   * VFS cache quota lives on the dedicated scratch disk (bind-mounted /cache)
#
# OCI labels point back at this public repository.
FROM alpine:3.20

ARG RCLONE_VERSION=1.76.1
ARG TARGETARCH

LABEL org.opencontainers.image.title="photo-gallery-compose rclone-mounter" \
      org.opencontainers.image.description="Hardened read-only rclone FUSE mounter (MEGA / S3 / Teldrive WebDAV) with VFS scratch quota and clean teardown" \
      org.opencontainers.image.source="https://github.com/sharmasecureservicesusa/photo-gallery-compose" \
      org.opencontainers.image.url="https://github.com/sharmasecureservicesusa/photo-gallery-compose" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.vendor="sharmasecureservicesusa" \
      org.opencontainers.image.version="${RCLONE_VERSION}"

# hadolint ignore=DL3018
# NOTE: package pins are the current Alpine 3.20 index versions — refresh
# them whenever the base image tag is bumped.
RUN apk add --no-cache \
        ca-certificates=20261020-r0 \
        fuse3=3.16.2-r0 \
        tini=0.19.0-r3 \
        tzdata=2026b-r0 \
        unzip=6.0-r14 \
        curl=8.14.1-r2 && \
    curl -fsSL --retry 5 --retry-delay 2 \
        "https://github.com/rclone/rclone/releases/download/v${RCLONE_VERSION}/rclone-v${RCLONE_VERSION}-linux-${TARGETARCH}.zip" \
        -o /tmp/rclone.zip && \
    unzip -q /tmp/rclone.zip -d /tmp && \
    cp "/tmp/rclone-v${RCLONE_VERSION}-linux-${TARGETARCH}/rclone" /usr/local/bin/rclone && \
    chmod 0755 /usr/local/bin/rclone && \
    rm -rf /tmp/rclone.zip /tmp/rclone-v* && \
    mkdir -p /config /cache /mnt/remote

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
COPY healthcheck.sh /usr/local/bin/healthcheck.sh
RUN chmod 0755 /usr/local/bin/entrypoint.sh /usr/local/bin/healthcheck.sh

# FUSE mounts require root; keep root but pin the working set.
USER root
WORKDIR /mnt

ENTRYPOINT ["/sbin/tini", "--", "/usr/local/bin/entrypoint.sh"]
HEALTHCHECK --interval=30s --timeout=10s --start-period=30s --retries=3 \
    CMD ["/usr/local/bin/healthcheck.sh"]
