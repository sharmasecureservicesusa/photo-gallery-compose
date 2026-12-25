# Authentik SSO — ForwardAuth + native OIDC for every gallery

This stack uses [Authentik](https://goauthentik.io) as the single identity
provider for **all six** gallery-related services:

| Service | Host | Auth style |
|---|---|---|
| Teldrive | `teldrive.<BASE_DOMAIN>` | ForwardAuth (WebDAV/API bypassed) |
| PhotoPrism | `photoprism.<BASE_DOMAIN>` | ForwardAuth |
| PhotoStructure | `photostructure.<BASE_DOMAIN>` | ForwardAuth |
| Lychee | `lychee.<BASE_DOMAIN>` | Native OIDC |
| Immich | `immich.<BASE_DOMAIN>` | ForwardAuth (API/mobile bypassed) + native OIDC |
| PiGallery2 | `pigallery.<BASE_DOMAIN>` | ForwardAuth |
| Authentik itself | `auth.<BASE_DOMAIN>` | (the IdP — never behind itself) |

## 1. Architecture

```
                ┌────────────────────────────────────────────────────┐
  Browser ──►   │ Traefik v3 (edge, :443)                            │
                │   ├── secure-headers@file                          │
                │   └── authentik-forwardauth@file ──► authentik-    │
                │         server:9000/outpost.goauthentik.io         │
                └───────────────┬────────────────────────────────────┘
                                │ (proxy network)
      ┌─────────────┬───────────┼───────────┬──────────────┐
      ▼             ▼           ▼           ▼              ▼
  teldrive     photoprism  photostructure  lychee      pigallery2
      │            │           │          (OIDC)          │
      └────────────┴───────────┴────────────┴──────────────┘
              backend network: postgres / mariadb / redis / oidc
```

- **ForwardAuth** is provided by Authentik's **Embedded Proxy Outpost**,
  running inside `authentik-server`. Traefik forwards every protected request
  to `http://authentik-server:9000/outpost.goauthentik.io/auth/traefik`.
- The **`authentik-blueprints`** image
  (`docker/authentik-blueprints/blueprints/galleries-sso.yaml`) declaratively
  creates Proxy providers (Teldrive, PhotoPrism, PhotoStructure, PiGallery2),
  OIDC providers (Lychee, Immich), their Applications, and binds all proxy
  providers to the Embedded Outpost. Authentik auto-imports blueprints from
  `/blueprints` on startup.
- The middleware is defined once in
  `config/traefik/dynamic/middlewares.yml` (`authentik-forwardauth@file`) and
  attached per-router in `docker-compose.yml` labels.

## 2. First-run checklist

1. Set `BASE_DOMAIN` and `AUTHENTIK_HOST` in `.env`, then start the stack on
   the host (`docker compose up -d`). **Never** start it from CI — CI only
   lints, validates and publishes images.
2. Visit `https://auth.<BASE_DOMAIN>` and log in with
   `akadmin` / `AUTHENTIK_BOOTSTRAP_PASSWORD`.
3. Fix the blueprint placeholders for your real domain:
   `Applications → Providers → <provider> → External host` must match the
   public URL (or edit `galleries-sso.yaml` before first boot and delete /
   re-import the BlueprintInstance).
4. Rotate the OIDC client secrets (Lychee, Immich) from the Authentik UI and
   mirror them into `.env`
   (`LYCHEE_OIDC_CLIENT_SECRET` / `IMMICH_OIDC_CLIENT_SECRET`).

## 3. Native OIDC wiring

### Lychee
- Blueprint creates the confidential OIDC provider `pgc-lychee-oidc`
  (client id `lychee`), callback
  `https://lychee.<BASE_DOMAIN>/auth/oidc/authenticate`.
- In `docker-compose.yml` set `OIDC_ENABLED: "true"` once the real client
  secret is in `.env`. Lychee discovers issuer, scopes and endpoints from
  `https://auth.<BASE_DOMAIN>/application/o/lychee/.well-known/openid-configuration`.
- Recommended: create a matching **LDAP/local** Lychee user on first login
  (Lychee auto-creates from OIDC claims with `OIDC_ADD_USER_MODE` semantics).

### Immich
- Blueprint creates `pgc-immich-oidc` (client id `immich`) with both the web
  callback (`https://immich.<BASE_DOMAIN>/auth/login`) and the mobile app
  callback (`app.immich:///oauth-callback`).
- In the Immich admin UI: *OAuth → Issuer URL*
  `https://auth.<BASE_DOMAIN>/application/o/immich/`, client id `immich`,
  and enable *Auto Register*.
- Mobile clients **do not** traverse ForwardAuth: the Traefik router
  `immich-api` (priority 100) bypasses ForwardAuth for `/api`, `/socket.io`
  and `/.well-known/immich`, leaving API-key authentication to Immich itself.

## 4. Internal/token bypass rules (summary)

| Route | Router | ForwardAuth? | Protects with |
|---|---|---|---|
| `teldrive` `/dav`, `/api` | `teldrive-dav` (priority 100) | No | Teldrive WebDAV credentials / session tokens |
| `teldrive` everything else | `teldrive` | Yes | Authentik session |
| `immich` `/api`, `/socket.io`, `/.well-known/immich` | `immich-api` (priority 100) | No | Immich API keys |
| `immich` web UI | `immich` | Yes (+ OIDC) | Authentik session |
| rclone → Teldrive WebDAV | internal (`backend` network) | n/a | never leaves the host |

## 5. Notes & gotchas

- The **embedded outpost** needs no extra container; only
  `authentik-server` must be reachable from Traefik on the `proxy` network.
- If you later deploy a dedicated outpost, point the ForwardAuth address in
  `config/traefik/dynamic/middlewares.yml` at it and `docker compose restart traefik`.
- Blueprint re-imports are idempotent: identifiers keep resources stable;
  changing `external_host` in the file re-applies on next worker sync.
- MFA/policy hardening (e.g. require 2FA for the `photoprism` app) is done
  with Authentik policies bound to the application — out of scope here.
