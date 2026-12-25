# traefik-proxy — pre-validated Traefik v3 wrapper
#
# Design:
#   * pinned Traefik v3 image (no :latest)
#   * static configuration baked into the image (entrypoints, providers,
#     ACME resolver, ping) so the running edge is reproducible
#   * dynamic middlewares/routers come from the mounted file provider
#   * healthcheck via the built-in ping endpoint
#
# OCI labels point back at this public repository.
FROM traefik:v3.1

LABEL org.opencontainers.image.title="photo-gallery-compose traefik-proxy" \
      org.opencontainers.image.description="Pre-validated Traefik v3 wrapper with baked static defaults (ACME, redirect, ping, docker+file providers)" \
      org.opencontainers.image.source="https://github.com/sharmasecureservicesusa/photo-gallery-compose" \
      org.opencontainers.image.url="https://github.com/sharmasecureservicesusa/photo-gallery-compose" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.vendor="sharmasecureservicesusa" \
      org.opencontainers.image.version="3.1"

# Static configuration only; dynamic config is volume-mounted read-only.
COPY traefik.yml /etc/traefik/traefik.yml
RUN chmod 0444 /etc/traefik/traefik.yml

USER root
