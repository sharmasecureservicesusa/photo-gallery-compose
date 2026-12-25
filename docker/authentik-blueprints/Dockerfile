# authentik-blueprints — declarative SSO bundle for the gallery stack
#
# Design:
#   * tiny pinned Alpine base carrying ONLY declarative blueprints
#   * mounted read-only into authentik-server & authentik-worker at /blueprints
#   * Authentik imports blueprints automatically on startup
#
# OCI labels point back at this public repository.
FROM alpine:3.20

LABEL org.opencontainers.image.title="photo-gallery-compose authentik-blueprints" \
      org.opencontainers.image.description="Declarative Authentik blueprints: Proxy + OIDC providers, applications and embedded outpost bindings for Teldrive and the gallery apps" \
      org.opencontainers.image.source="https://github.com/sharmasecureservicesusa/photo-gallery-compose" \
      org.opencontainers.image.url="https://github.com/sharmasecureservicesusa/photo-gallery-compose" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.vendor="sharmasecureservicesusa" \
      org.opencontainers.image.version="1.0.0"

# No package installation needed: static data-only image.
COPY blueprints/ /blueprints/

# Data-only image: nothing runs.
USER 65534:65534
ENTRYPOINT ["/bin/true"]
