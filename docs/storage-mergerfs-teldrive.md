# Storage: rclone cloud mounts → MergerFS union → read-only gallery apps

This document explains the storage layer: how MEGA, S3/S4-compatible object
storage and **Teldrive (Telegram)** are mounted read-only over FUSE, united
into a single master media path by **MergerFS**, and consumed by PhotoPrism,
PhotoStructure, Lychee, Immich and PiGallery2 **without any app ever being
able to modify a cloud original**.

## 1. Data flow

```
 MEGA (rclone)      S3/S4 (rclone)      Teldrive (WebDAV via rclone)
     │                   │                        │
     │  :rshared         │  :rshared              │  :rshared
     ▼                   ▼                        ▼
 ./mounts/remotes/mega  ./mounts/remotes/s3  ./mounts/remotes/teldrive
     └───────────────────┴───────────┬────────────┘
                          MergerFS (RO, erofs, :rshared)
                                     ▼
                     ./mounts/merged   ← MERGERFS_EXPORT_DIR
                        (+ optional ./mounts/local-originals branch)
        each gallery app bind-mounts it strictly  :ro,rslave
                                     ▼
  writables live ONLY on the scratch disk:  ./scratch/<app>/...
```

Key guarantees:

- **Cloud originals are sacred.** Every gallery container mounts the union
  `:ro,rslave`; rclone mounts are `--read-only --allow-other`; MergerFS runs
  with `ro` and `category.create=erofs`. There is no write path to any
  remote, ever.
- **`rslave` propagation.** Because every app binds with slave propagation, a
  cloud reconnect / remount underneath propagates into running containers —
  **no container restarts** are needed when rclone re-establishes a mount.
- **`rshared` mounts root.** `${MOUNTS_ROOT}` must be `rshared` on the host
  (`scripts/init-host.sh` does `mount --bind` + `mount --make-rshared`) so
  FUSE mounts created inside containers appear on the host and vice versa.
- **Scratch isolation.** Thumbnails, transcoding, sidecars, caches and all
  databases live under `${SCRATCH_PATH}/<app>/` (each app `:rw`), and DBs
  under `./db/<service>/` — never inside the union.

## 2. Teldrive & the rclone bridge

1. Deploy Teldrive with `config/teldrive.toml` (copy the `.example`) and your
   Telegram `app-id` / `app-hash` / **session string** / bot tokens.
2. Complete Teldrive's first-run setup at `https://teldrive.<BASE_DOMAIN>`
   (create the storage channel, add the bot as admin).
3. Enable the WebDAV bridge in `teldrive.toml`
   (`[webdav] username/password`) — the compose file also injects the same
   credentials via `TELDRIVE_WEBDAV_*`.
4. Obfuscate the WebDAV password for rclone:
   `rclone obscure '<password>'` and put the result in
   `config/rclone.conf` under `[teldrive]` with
   `url = http://teldrive:8080/dav` (internal, over the `backend` network —
   this traffic never crosses the internet).
5. `rclone-teldrive` mounts it read-only at
   `./mounts/remotes/teldrive` with a full VFS cache under
   `./scratch/rclone-vfs/teldrive/`.

## 3. VFS caching strategy (protect your cloud egress)

Every mounter uses:

```
--read-only --allow-other --vfs-cache-mode full
--vfs-cache-max-size ${RCLONE_VFS_CACHE_MAX_SIZE:-25G}
--dir-cache-time 5m
```

- **Full VFS cache + scratch disk**: the first read of a media file is
  downloaded once into `./scratch/rclone-vfs/<remote>/`; every subsequent
  thumbnail/transcode pass over that file is served from the local NVMe/SSD.
  Without this, a gallery scanning 50k photos would hammer your cloud
  provider's egress repeatedly.
- **Per-remote caches** (`rclone-vfs/mega`, `rclone-vfs/s3`,
  `rclone-vfs/teldrive`) keep quota accounting clean and make it trivial to
  wipe a single misbehaving remote's cache.
- **Size the scratch disk for 60+ GB** — `25G` per remote × 3 remotes plus
  transcode scratch for Immich/PhotoPrism comfortably fits. `init-host.sh`
  warns when the backing filesystem is too small.
- `--dir-cache-time 5m` keeps folder listings fresh enough for periodic
  gallery scans while avoiding per-scan metadata storms.

## 4. MergerFS union

`docker/mergerfs-union/` waits (via `mountpoint -q`) until **all** rclone
mounters are healthy, then mounts:

```
/remotes/mega=RO:/remotes/s3=RO:/remotes/teldrive=RO[:/remotes/local=RO]
```

at `${MERGERFS_EXPORT_DIR:-./mounts/merged}` with:

```
ro,allow_other,use_ino,cache.files=partial,dropcacheonclose=true,category.create=erofs
```

- `category.create=erofs` — create-class operations are errors: nothing can
  write through the union.
- `cache.files=partial,dropcacheonclose=true` — safe page-cache behaviour for
  FUSE-backed reads.
- A `.mount-healthy` sentinel is briefly written+read on the union; the
  container healthcheck goes green only then, and `lychee-sync` gates on it.
- Optionally set `LOCAL_ORIGINALS_DIR` (e.g. a fast local folder of originals)
  to union it read-only as a fourth branch.

## 5. Read-only contract for gallery apps

| App | Union mount | Writable scratch |
|---|---|---|
| PhotoPrism | `/photoprism/originals:ro,rslave` + `PHOTOPRISM_READONLY=true` | `./scratch/photoprism/storage` |
| PhotoStructure | `/ps/originals:ro,rslave`, `PS_COPY_ASSETS_TO_LIBRARY=false` | `library`, `tmp`, `config`, `logs` |
| Lychee | `/import/originals:ro,rslave` (symlink imports) | `uploads`, `sym`, `conf`, `logs` |
| Immich | `/mnt/media/originals:ro,rslave` (External Library) | `upload`, `cache` |
| PiGallery2 | `/app/data/images:ro,rslave` | `config`, `db`, `tmp` |

`lychee-sync` deserves a special note: it only runs
`php artisan lychee:sync /import/originals --skip_duplicates=1
--import_via_symlink=1` **after** the union sentinel appears. If a cloud
remote drops, the sentinel never (re)appears, the sync is skipped, and your
indexed albums are preserved — the sidecar never deletes anything.

## 6. FUSE host requirements (one-time)

`scripts/init-host.sh` automates all of this; manually it is:

```bash
# allow non-root FUSE with --allow-other
grep -q '^user_allow_other' /etc/fuse.conf || echo 'user_allow_other' >> /etc/fuse.conf

# rshared propagation for the mounts tree
mkdir -p ./mounts
sudo mount --bind ./mounts ./mounts
sudo mount --make-rshared ./mounts

# container capability set used by the mounters:
#   cap_add: SYS_ADMIN, devices: /dev/fuse, security_opt: apparmor:unconfined
```

Notes:

- If the host runs AppArmor (Ubuntu), `apparmor:unconfined` is required for
  the mounter containers; on hosts without AppArmor it is a no-op.
- Nested-Docker (DinD) environments generally **cannot** do this — FUSE
  mounts must live on a real host or a VM with `/dev/fuse`.
- To unmount manually: `fusermount3 -uz ./mounts/merged` (the containers do
  exactly this on SIGTERM/SIGINT).
