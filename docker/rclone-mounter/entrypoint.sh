#!/bin/sh
# rclone-mounter entrypoint — mounts a single cloud remote read-only.
#
# Required env:
#   REMOTE_NAME          remote name inside the rclone config (mega|s3|teldrive|...)
#   RCLONE_CONFIG_PATH   path to the rclone config file inside the container
#   RCLONE_VFS_CACHE_DIR path to the per-remote VFS cache directory (/cache)
#   MOUNT_TARGET         container-side mountpoint (/mnt/remote)
# Optional env (see docker-compose.yml for defaults):
#   EXTRA_MOUNT_OPTS     extra rclone mount flags appended verbatim
set -eu

REMOTE_NAME="${REMOTE_NAME:?REMOTE_NAME is required}"
RCLONE_CONFIG_PATH="${RCLONE_CONFIG_PATH:-/config/rclone.conf}"
CACHE_DIR="${RCLONE_VFS_CACHE_DIR:-/cache}"
MOUNT_TARGET="${MOUNT_TARGET:-/mnt/remote}"
VFS_CACHE_MAX_SIZE="${RCLONE_VFS_CACHE_MAX_SIZE:-25G}"
DIR_CACHE_TIME="${RCLONE_DIR_CACHE_TIME:-5m}"
VFS_READ_CHUNK_SIZE="${RCLONE_VFS_READ_CHUNK_SIZE:-16M}"
BUFFER_SIZE="${RCLONE_BUFFER_SIZE:-16M}"
EXTRA_MOUNT_OPTS="${EXTRA_MOUNT_OPTS:-}"

log() {
    printf '[rclone-mounter:%s] %s\n' "${REMOTE_NAME}" "$1"
}

teardown() {
    log "signal received: unmounting ${MOUNT_TARGET}"
    # fusermount3 -uz: lazy, force-free unmount that survives stale fds.
    fusermount3 -uz "${MOUNT_TARGET}" 2>/dev/null || true
    exit 0
}
trap teardown TERM INT

# --- Preflight ---------------------------------------------------------------
if [ ! -f "${RCLONE_CONFIG_PATH}" ]; then
    log "ERROR: rclone config not found at ${RCLONE_CONFIG_PATH}"
    exit 1
fi
if ! rclone listremotes --config "${RCLONE_CONFIG_PATH}" | grep -qi "^${REMOTE_NAME}:$"; then
    log "ERROR: remote '${REMOTE_NAME}' not present in ${RCLONE_CONFIG_PATH}"
    exit 1
fi
mkdir -p "${MOUNT_TARGET}" "${CACHE_DIR}"
chmod 0700 "${CACHE_DIR}" 2>/dev/null || true

# Disk quota sanity for the scratch cache: fail fast if the mount is not
# writable (e.g. scratch disk not provisioned by scripts/init-host.sh).
if ! touch "${CACHE_DIR}/.write-test" 2>/dev/null; then
    log "ERROR: VFS cache dir ${CACHE_DIR} is not writable"
    exit 1
fi
rm -f "${CACHE_DIR}/.write-test"

log "mounting remote '${REMOTE_NAME}' at ${MOUNT_TARGET} (read-only, vfs cache ${VFS_CACHE_MAX_SIZE})"

# Read-only, allow-other, full VFS caching on the dedicated scratch disk.
# --allow-non-empty is REQUIRED in container contexts: the mount target is a
# bind-mounted host directory, which rclone's mount guard otherwise rejects
# as "directory already mounted" (observed on both Docker and Podman).
# shellcheck disable=SC2086
rclone mount \
    --config "${RCLONE_CONFIG_PATH}" \
    --read-only \
    --allow-other \
    --allow-non-empty \
    --vfs-cache-mode full \
    --vfs-cache-max-size "${VFS_CACHE_MAX_SIZE}" \
    --dir-cache-time "${DIR_CACHE_TIME}" \
    --vfs-read-chunk-size "${VFS_READ_CHUNK_SIZE}" \
    --buffer-size "${BUFFER_SIZE}" \
    --log-level INFO \
    ${EXTRA_MOUNT_OPTS} \
    "${REMOTE_NAME}:" "${MOUNT_TARGET}" &
RCLONE_PID=$!

wait "${RCLONE_PID}"
