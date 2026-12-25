# mergerfs-union — unites read-only cloud remotes into one master media path
#
# Design:
#   * pinned Debian base; official mergerfs .deb fetched via ADD (no curl in
#     the image — avoids apt version pins that conflict with the base's own
#     security-patched packages)
#   * waits for every upstream branch mountpoint to be ready before uniting
#   * read-only union with FUSE-optimized flags (category.create=erofs)
#   * graceful `fusermount3 -uz` teardown on SIGTERM/SIGINT
#   * healthcheck verifies the union is a live mountpoint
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

# Fetch the version-pinned official mergerfs .deb for bookworm (amd64/arm64).
# ADD (not COPY) is required here: the source is a remote URL.
ADD "https://github.com/trapexit/mergerfs/releases/download/${MERGERFS_VERSION}/mergerfs_${MERGERFS_VERSION}.debian-bookworm_${TARGETARCH}.deb" /tmp/mergerfs.deb

# hadolint ignore=DL3008
# Only the version-pinned mergerfs .deb is installed; its transitive deps
# (fuse3/libfuse3) resolve against the base image's own package set, so no
# downgrades are forced and no other packages are pinned here.
RUN apt-get update && \
    apt-get install -y --no-install-recommends /tmp/mergerfs.deb && \
    rm -f /tmp/mergerfs.deb && \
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
