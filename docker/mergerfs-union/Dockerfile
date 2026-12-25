# mergerfs-union — unites read-only cloud remotes into one master media path
#
# Design:
#   * pinned Debian base; official mergerfs .deb for bookworm (amd64/arm64)
#   * waits for every upstream branch mountpoint to be ready before uniting
#   * read-only union with FUSE-optimized flags (category.create=erofs)
#   * graceful `fusermount3 -uz` teardown on SIGTERM/SIGINT
#   * drops a `.mount-healthy` sentinel on the union for downstream sidecars
#
# OCI labels point back at this public repository.
FROM debian:bookworm-slim

ARG MERGERFS_VERSION=2.42.0
ARG TARGETARCH

LABEL org.opencontainers.image.title="photo-gallery-compose mergerfs-union" \
      org.opencontainers.image.description="Read-only MergerFS FUSE union of cloud remotes (MEGA + S3 + Teldrive) with mountpoint gating and graceful teardown" \
      org.opencontainers.image.source="https://github.com/sharmasecureservicesusa/photo-gallery-compose" \
      org.opencontainers.image.url="https://github.com/sharmasecureservicesusa/photo-gallery-compose" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.vendor="sharmasecureservicesusa" \
      org.opencontainers.image.version="${MERGERFS_VERSION}"

# hadolint ignore=DL3008
# NOTE: package pins are the current Debian 12 (bookworm) versions — refresh
# them whenever the base image tag is bumped.
RUN apt-get update && \
    apt-get install -y --no-install-recommends \
        ca-certificates=20230311+deb12u1 \
        curl=7.88.1-10+deb12u15 \
        util-linux=2.38.1-5+deb12u3 && \
    curl -fsSL --retry 5 --retry-delay 2 \
        "https://github.com/trapexit/mergerfs/releases/download/${MERGERFS_VERSION}/mergerfs_${MERGERFS_VERSION}.debian-bookworm_${TARGETARCH}.deb" \
        -o /tmp/mergerfs.deb && \
    dpkg -i /tmp/mergerfs.deb && \
    rm -f /tmp/mergerfs.deb && \
    apt-get purge -y curl && \
    apt-get autoremove -y && \
    rm -rf /var/lib/apt/lists/* && \
    mkdir -p /remotes /mnt/merged

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
COPY healthcheck.sh /usr/local/bin/healthcheck.sh
RUN chmod 0755 /usr/local/bin/entrypoint.sh /usr/local/bin/healthcheck.sh

# FUSE mounts require root; keep root but pin the working set.
USER root
WORKDIR /mnt

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
HEALTHCHECK --interval=30s --timeout=10s --start-period=30s --retries=3 \
    CMD ["/usr/local/bin/healthcheck.sh"]
