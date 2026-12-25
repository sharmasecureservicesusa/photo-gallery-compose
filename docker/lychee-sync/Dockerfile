# lychee-sync — cron/CLI sidecar for non-destructive union imports
#
# Design:
#   * built on the pinned official Lychee image so `php artisan lychee:sync`
#     runs against the exact same codebase and DB schema as the app
#   * waits for the mergerfs union sentinel file (.mount-healthy) before any
#     sync so a temporary cloud drop can never wipe indexed albums
#   * strictly non-destructive: --skip_duplicates=1 --import_via_symlink=1
#
# OCI labels point back at this public repository.
FROM lycheeorg/lychee:v8.0.0

LABEL org.opencontainers.image.title="photo-gallery-compose lychee-sync" \
      org.opencontainers.image.description="Non-destructive Lychee symlink-sync sidecar gated on the MergerFS union sentinel" \
      org.opencontainers.image.source="https://github.com/sharmasecureservicesusa/photo-gallery-compose" \
      org.opencontainers.image.url="https://github.com/sharmasecureservicesusa/photo-gallery-compose" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.vendor="sharmasecureservicesusa" \
      org.opencontainers.image.version="1.0.0"

COPY lychee-sync.sh /usr/local/bin/lychee-sync.sh
RUN chmod 0755 /usr/local/bin/lychee-sync.sh

USER root
WORKDIR /app

# One-shot by default; cron/loop mode via LYCHEE_SYNC_INTERVAL_MINUTES.
ENTRYPOINT ["/usr/local/bin/lychee-sync.sh"]
