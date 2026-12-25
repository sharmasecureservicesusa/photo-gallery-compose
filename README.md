# photo-gallery-compose

A production-shaped, **read-only-first** self-hosted photo gallery stack:
your media lives on **cloud storage** (MEGA, S3/S4-compatible object storage,
and **Teldrive** over Telegram), is mounted **read-only over FUSE** with
rclone, united by **MergerFS** into a single master library, and served by
five gallery apps behind **Traefik v3 + Authentik SSO**.

> ⚠️ **This repository never deploys anything itself.** All linting, Compose
> schema validation, multi-arch image builds and registry publishing run
> **exclusively in GitHub Actions** (see `.github/workflows/`). Operators run
> `docker compose up` on their own host only.

## Components

| Layer | Service | Notes |
|---|---|---|
| Edge | **Traefik v3** (`docker/traefik-proxy/`) | only service with host ports 80/443; ACME TLS; security headers; ForwardAuth |
| SSO | **Authentik** (+ postgres + redis) | Embedded outpost ForwardAuth; native OIDC for Lychee & Immich; declarative blueprints (`docker/authentik-blueprints/`) |
| Cloud drive | **Teldrive** (+ postgres) | Web UI behind SSO; internal WebDAV endpoint for rclone |
| Mounting | **rclone-mounter** ×3 (`docker/rclone-mounter/`) | MEGA, S3/S4, Teldrive — `--read-only --allow-other --vfs-cache-mode full` |
| Union | **mergerfs-union** (`docker/mergerfs-union/`) | `ro,category.create=erofs` union → `./mounts/merged` |
| Gallery | **PhotoPrism** (+ MariaDB) | originals `:ro,rslave`, `PHOTOPRISM_READONLY=true` |
| Gallery | **PhotoStructure** | `PS_COPY_ASSETS_TO_LIBRARY=false`, low-concurrency FUSE tuning |
| Gallery | **Lychee** (+ MariaDB + redis + `lychee-sync`) | symlink imports gated on the mount sentinel |
| Gallery | **Immich** (+ ML + redis + pgvecto.rs postgres) | External Library `:ro,rslave` |
| Gallery | **PiGallery2** | `:ro,rslave` images |
| Sync | **lychee-sync** (`docker/lychee-sync/`) | non-destructive cron/CLI sidecar |

## Networks & isolation

- `proxy` — edge-facing (Traefik, Authentik, Teldrive UI, gallery UIs)
- `storage` — FUSE mounters + MergerFS only
- `backend` — databases, redis, ML, internal APIs (nothing published)

Only **Traefik** maps host ports (`80`, `443`).

## Read-only contract

- rclone mounts: `--read-only --allow-other --vfs-cache-mode full`
- MergerFS: `ro,...,category.create=erofs`
- Every gallery app binds the union **`:ro,rslave`** — remounts propagate
  without restarts and no app can alter, move, rename or delete originals
- All writable state (thumbnails, transcodes, caches, DBs) lives in
  `./scratch/<app>/` and `./db/<service>/` on a dedicated scratch disk

## Quick start (operator, on your own host)

```bash
git clone https://github.com/sharmasecureservicesusa/photo-gallery-compose.git
cd photo-gallery-compose
sudo ./scripts/init-host.sh          # FUSE conf, rshared tree, scratch dirs, secrets
cp config/rclone.conf.example config/rclone.conf
cp config/teldrive.toml.example config/teldrive.toml
$EDITOR .env config/rclone.conf config/teldrive.toml
docker compose up -d                 # manually, on the host — never from CI
```

Then follow:

- [`docs/storage-mergerfs-teldrive.md`](docs/storage-mergerfs-teldrive.md) — Teldrive first-session setup, the rclone WebDAV bridge, FUSE/`rshared` requirements, VFS cache sizing
- [`docs/authentik-sso.md`](docs/authentik-sso.md) — blueprints, OIDC wiring for Lychee/Immich, ForwardAuth, bypass rules

## CI (GitHub Actions)

| Workflow | What it does |
|---|---|
| `lint.yml` | `hadolint` (all Dockerfiles), `shellcheck` (all scripts), `yamllint` |
| `compose-validate.yml` | `docker compose config` schema validation with dummy-safe env |
| `build-publish.yml` | multi-arch (`amd64`+`arm64`) buildx → public GHCR |
| `deploy-test.yml` | **deploys a lean test stack on GitHub-hosted runners** (docker **and** podman) with MinIO as a credential-free S3 stand-in: rclone mount → mergerfs union → read-only gallery apps, MariaDB + Redis, sync sidecar; assertions in `tests/deploy-test/scripts/smoke.sh` |

Published public images (referenced alongside `build:` contexts):

```
ghcr.io/sharmasecureservicesusa/photo-gallery-compose/rclone-mounter
ghcr.io/sharmasecureservicesusa/photo-gallery-compose/mergerfs-union
ghcr.io/sharmasecureservicesusa/photo-gallery-compose/lychee-sync
ghcr.io/sharmasecureservicesusa/photo-gallery-compose/authentik-blueprints
ghcr.io/sharmasecureservicesusa/photo-gallery-compose/traefik-proxy
```

## Cache & storage policy (Redis + PCI/NVMe SSD)

Redis is wired for **every database-backed app that supports it** — the
remaining apps use their own in-memory caches and take no Redis service:

| App | Primary store | Redis cache |
|---|---|---|
| Authentik | PostgreSQL | ✅ `authentik-redis` |
| Lychee | MariaDB | ✅ `lychee-redis` |
| Immich | PostgreSQL (pgvecto.rs) | ✅ `immich-redis` |
| Teldrive | PostgreSQL | ❌ in-memory `[cache.memory]` only (upstream has no Redis support) |
| PhotoPrism | MariaDB | ❌ internal cache (no Redis support upstream) |
| PhotoStructure | SQLite | ❌ internal cache |
| PiGallery2 | SQLite | ❌ internal cache |

**Storage placement:** point `SCRATCH_PATH` *and* the `db/` volumes at the
PCIe/NVMe SSD — VFS cache churn, thumbnails, transcodes and database random
I/O are the hot path; the cloud/union layer behind them is cold storage. See
[`docs/storage-mergerfs-teldrive.md`](docs/storage-mergerfs-teldrive.md#6-nvme--ssd-placement)
for sizing guidance.

## Security posture

- Strict `.gitignore`: `.env`, `*.pem`/`*.key`, `acme.json`, `rclone.conf`,
  `teldrive.toml`, sessions/JWT keys, `mounts/`, `db/`, `scratch/`, SQLite
  files and editor/OS artifacts are never committed
- Every tracked Dockerfile carries OCI labels pointing back at this repo,
  pins its base and upstream tool versions, and passes `hadolint`
- FUSE containers use the minimal capability set (`SYS_ADMIN` + `/dev/fuse`),
  never `privileged`
- `scripts/init-host.sh` generates random secrets, locks `acme.json` to 0600
  and **never** deploys anything

## License

[MIT](LICENSE)
