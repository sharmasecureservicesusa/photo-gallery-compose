#!/usr/bin/env bash
# =============================================================================
# scripts/init-host.sh — one-time host preparation for photo-gallery-compose
#
# Prepares a Linux Docker host so the FUSE/union layer can operate safely:
#   1. enables user_allow_other in /etc/fuse.conf
#   2. creates the mount tree (remotes/*, merged) and marks it rshared
#   3. creates the 60+ GB scratch layout (including rclone-vfs/<remote>/)
#   4. locks down acme.json to 0600
#   5. generates .env with strong random secrets from .env.example
#
# This script NEVER deploys anything. It only prepares directories,
# permissions and configuration. Run `docker compose up` manually afterwards.
#
# Usage:  sudo ./scripts/init-host.sh [project_dir]
# =============================================================================
set -euo pipefail
IFS=$'\n\t'

PROJECT_DIR="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
cd "${PROJECT_DIR}"

log() { printf '[init-host] %s\n' "$1"; }
fail() { printf '[init-host] ERROR: %s\n' "$1" >&2; exit 1; }

# --- 0. Sanity ----------------------------------------------------------------
[[ ${EUID} -eq 0 ]] || fail "run with sudo/root (FUSE config + rshared need root)"
[[ -f .env.example ]] || fail ".env.example not found in ${PROJECT_DIR}"

# --- 1. FUSE: allow other users (required by --allow-other mounts) ------------
FUSE_CONF="/etc/fuse.conf"
if grep -Eq '^[[:space:]]*user_allow_other' "${FUSE_CONF}" 2>/dev/null; then
    log "/etc/fuse.conf already enables user_allow_other"
else
    printf '\n# photo-gallery-compose: allow non-root FUSE mounts with --allow-other\nuser_allow_other\n' >> "${FUSE_CONF}"
    log "enabled user_allow_other in ${FUSE_CONF}"
fi

# --- 2. Mount tree ------------------------------------------------------------
MOUNTS_ROOT="${MOUNTS_ROOT:-${PROJECT_DIR}/mounts}"
SCRATCH_PATH="${SCRATCH_PATH:-${PROJECT_DIR}/scratch}"

mkdir -p "${MOUNTS_ROOT}/remotes/mega" \
         "${MOUNTS_ROOT}/remotes/s3" \
         "${MOUNTS_ROOT}/remotes/teldrive" \
         "${MOUNTS_ROOT}/merged" \
         "${SCRATCH_PATH}/rclone-vfs/mega" \
         "${SCRATCH_PATH}/rclone-vfs/s3" \
         "${SCRATCH_PATH}/rclone-vfs/teldrive" \
         "${SCRATCH_PATH}/photoprism/storage" \
         "${SCRATCH_PATH}/photostructure/library" \
         "${SCRATCH_PATH}/photostructure/tmp" \
         "${SCRATCH_PATH}/photostructure/config" \
         "${SCRATCH_PATH}/photostructure/logs" \
         "${SCRATCH_PATH}/lychee/uploads" \
         "${SCRATCH_PATH}/lychee/sym" \
         "${SCRATCH_PATH}/lychee/conf" \
         "${SCRATCH_PATH}/lychee/logs" \
         "${SCRATCH_PATH}/immich/upload" \
         "${SCRATCH_PATH}/immich/cache" \
         "${SCRATCH_PATH}/pigallery2/config" \
         "${SCRATCH_PATH}/pigallery2/db" \
         "${SCRATCH_PATH}/pigallery2/tmp" \
         "${SCRATCH_PATH}/traefik" \
         "${SCRATCH_PATH}/teldrive" \
         "${PROJECT_DIR}/db/photoprism" \
         "${PROJECT_DIR}/db/lychee" \
         "${PROJECT_DIR}/db/immich" \
         "${PROJECT_DIR}/db/authentik" \
         "${PROJECT_DIR}/db/teldrive" \
         "${PROJECT_DIR}/config/traefik/dynamic"
log "created mount, scratch and db directory tree"

# Bind-propagation: mounts (and their future remounts) must propagate between
# the host and containers. rshared on the mounts root achieves that.
if ! findmnt -n -o PROPAGATION "${MOUNTS_ROOT}" 2>/dev/null | grep -q shared; then
    log "making ${MOUNTS_ROOT} rshared (bind propagation)"
    mount --bind "${MOUNTS_ROOT}" "${MOUNTS_ROOT}"
    mount --make-rshared "${MOUNTS_ROOT}"
else
    log "${MOUNTS_ROOT} already shared"
fi

# Scratch sizing hint: this is a layout script, not a disk provisioner.
if command -v df >/dev/null 2>&1; then
    avail_gb=$(df --output=avail -BG "${SCRATCH_PATH}" | tail -1 | tr -dc '0-9')
    if (( avail_gb < 60 )); then
        log "WARNING: ${SCRATCH_PATH} has only ${avail_gb}G free; 60+ GB is recommended"
        log "         (point SCRATCH_PATH at a dedicated NVMe/SSD volume in .env)"
    fi
fi

# --- 3. Permissions -------------------------------------------------------------
chmod 700 "${SCRATCH_PATH}" "${SCRATCH_PATH}"/rclone-vfs 2>/dev/null || true
ACME_FILE="${PROJECT_DIR}/config/traefik/acme.json"
if [[ -f "${ACME_FILE}" ]]; then
    chmod 0600 "${ACME_FILE}"
    log "locked ${ACME_FILE} to 0600"
else
    : > "${ACME_FILE}"
    chmod 0600 "${ACME_FILE}"
    log "created ${ACME_FILE} with 0600 (Traefik writes ACME state on first run)"
fi

# --- 4. Secrets / .env -----------------------------------------------------------
if [[ -f .env ]]; then
    log ".env already exists — leaving it untouched"
else
    cp .env.example .env
    rand_hex() { openssl rand -hex 32; }
    sed -i \
        -e "s|CHANGE_ME_pgsql_dummy_password|$(rand_hex)|" \
        -e "s|CHANGE_ME_docker_compose_authentik_dummy_secret_key|$(rand_hex)|" \
        -e "s|CHANGE_ME_authentik_dummy_password|$(rand_hex)|" \
        -e "s|CHANGE_ME_dummy_bootstrap_api_token_value|$(rand_hex)|" \
        -e "s|CHANGE_ME_lychee_oidc_dummy_secret|$(rand_hex)|" \
        -e "s|CHANGE_ME_immich_oidc_dummy_secret|$(rand_hex)|" \
        -e "s|CHANGE_ME_teldrive_dummy_password|$(rand_hex)|" \
        -e "s|CHANGE_ME_teldrive_jwt_dummy_secret|$(rand_hex)|" \
        -e "s|CHANGE_ME_teldrive_webdav_dummy|$(rand_hex)|" \
        -e "s|CHANGE_ME_photoprism_admin_dummy|$(rand_hex)|" \
        -e "s|CHANGE_ME_photoprism_db_dummy|$(rand_hex)|" \
        -e "s|CHANGE_ME_photoprism_root_dummy|$(rand_hex)|" \
        -e "s|CHANGE_ME_lychee_db_dummy|$(rand_hex)|" \
        -e "s|CHANGE_ME_lychee_root_dummy|$(rand_hex)|" \
        -e "s|CHANGE_ME_immich_db_dummy|$(rand_hex)|" \
        -e "s|LYCHEE_APP_KEY=base64:9DA/cDB2OiZ0BnYxx373HBYQgfFc0CnfyuH2mvvUwxo=|LYCHEE_APP_KEY=base64:$(openssl rand -base64 32)|" \
        .env
    log "generated .env with fresh random secrets — review BASE_DOMAIN/ACME_EMAIL next"
fi

# --- 5. Manual follow-ups --------------------------------------------------------
log "DONE. Next steps (manual, never automated here):"
log "  1. cp config/rclone.conf.example config/rclone.conf  (rclone obscure passwords)"
log "  2. cp config/teldrive.toml.example config/teldrive.toml (Telegram creds)"
log "  3. Review .env: BASE_DOMAIN, ACME_EMAIL, MOUNTS_ROOT, SCRATCH_PATH"
log "  4. docker compose up -d   (run on the HOST, never from CI)"
