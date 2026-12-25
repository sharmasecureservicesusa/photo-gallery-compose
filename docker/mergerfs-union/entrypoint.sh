#!/bin/bash
# mergerfs-union entrypoint — gates on upstream mount readiness, then unites
# all branches into a single read-only union with graceful signal handling.
#
# Required env:
#   MERGERFS_BRANCHES  colon-separated branches, each suffixed =RO
#                      (e.g. /remotes/mega=RO:/remotes/s3=RO:/remotes/teldrive=RO)
#   MERGE_TARGET       container-side union mountpoint (/mnt/merged)
#   SENTINEL_FILE      sentinel created on the union once healthy (.mount-healthy)
# Optional env:
#   LOCAL_ORIGINALS_DIR  container path of an extra read-only local branch
#   MERGERFS_OPTIONS     mergerfs option string (see docker-compose.yml)
set -euo pipefail

BRANCHES="${MERGERFS_BRANCHES:?MERGERFS_BRANCHES is required}"
MERGE_TARGET="${MERGE_TARGET:-/mnt/merged}"
SENTINEL_FILE="${SENTINEL_FILE:-.mount-healthy}"
# Underlying view of the union's host directory: the union itself is mounted
# READ-ONLY (ro/category.create=erofs), so the sentinel cannot be written
# through the FUSE mount. Instead it is written to the underlying directory
# via a second bind of the same host path — from there it is visible through
# the union, on the host, and in every app's rslave bind.
SENTINEL_DIR="${SENTINEL_DIR:-/union-underlying}"
LOCAL_ORIGINALS_DIR="${LOCAL_ORIGINALS_DIR:-}"
MERGERFS_OPTIONS="${MERGERFS_OPTIONS:-ro,allow_other,use_ino,cache.files=partial,dropcacheonclose=true,category.create=erofs}"
WAIT_TIMEOUT="${BRANCH_WAIT_TIMEOUT:-600}"

log() {
    printf '[mergerfs-union] %s\n' "$1"
}

teardown() {
    log "signal received: unmounting ${MERGE_TARGET}"
    if [ -e "${SENTINEL_DIR}/${SENTINEL_FILE}" ]; then
        rm -f "${SENTINEL_DIR}/${SENTINEL_FILE}" 2>/dev/null || true
    fi
    fusermount3 -uz "${MERGE_TARGET}" 2>/dev/null || true
    exit 0
}
trap teardown TERM INT

# --- Collect branch mountpoints (strip the =RO/=RW suffix) -------------------
MOUNTPOINTS=""
BRANCH_LIST="${BRANCHES}"
if [ -n "${LOCAL_ORIGINALS_DIR}" ] && [ -d "${LOCAL_ORIGINALS_DIR}" ]; then
    BRANCH_LIST="${BRANCH_LIST}:${LOCAL_ORIGINALS_DIR}=RO"
    log "adding local originals branch: ${LOCAL_ORIGINALS_DIR} (RO)"
fi
IFS=':' read -r -a BRANCH_ARRAY <<< "${BRANCH_LIST}"
for branch in "${BRANCH_ARRAY[@]}"; do
    [ -z "${branch}" ] && continue
    MOUNTPOINTS="${MOUNTPOINTS} ${branch%%=*}"
done
log "upstream branches:${MOUNTPOINTS}"

# --- Wait until every upstream branch is a live FUSE mount -------------------
elapsed=0
while :; do
    ready="true"
    for mp in ${MOUNTPOINTS}; do
        if ! mountpoint -q "${mp}"; then
            ready="false"
            log "waiting for upstream branch ${mp} ..."
        fi
    done
    [ "${ready}" = "true" ] && break
    if [ "${elapsed}" -ge "${WAIT_TIMEOUT}" ]; then
        log "ERROR: upstream branches not ready after ${WAIT_TIMEOUT}s"
        exit 1
    fi
    sleep 5
    elapsed=$((elapsed + 5))
done

log "all upstream branches ready: uniting into ${MERGE_TARGET}"
mkdir -p "${MERGE_TARGET}"

# shellcheck disable=SC2086
# -f: stay in the foreground — mergerfs daemonizes by default, which would
# make the entrypoint (and container) exit immediately after mounting.
mergerfs -f -o "${MERGERFS_OPTIONS}" ${BRANCH_LIST} "${MERGE_TARGET}" &
MERGERFS_PID=$!

# Wait for the union mountpoint itself.
elapsed=0
until mountpoint -q "${MERGE_TARGET}"; do
    if ! kill -0 "${MERGERFS_PID}" 2>/dev/null; then
        log "ERROR: mergerfs exited before mounting"
        exit 1
    fi
    if [ "${elapsed}" -ge 60 ]; then
        log "ERROR: union mountpoint not ready after 60s"
        exit 1
    fi
    sleep 2
    elapsed=$((elapsed + 2))
done

# Sentinel for downstream sidecars (lychee-sync): written to the UNDERLYING
# host dir (the union itself is read-only), then verified through the union.
# NOTE: this bind must NOT be rshared — shared binds form a peer group, so
# the FUSE union mounted on MERGE_TARGET would propagate onto this path too
# and make it read-only.
mkdir -p "${SENTINEL_DIR}" 2>/dev/null || true
touch_err="$(touch "${SENTINEL_DIR}/${SENTINEL_FILE}" 2>&1 || true)"
if [ -z "${touch_err}" ] && ls "${MERGE_TARGET}" >/dev/null 2>&1; then
    if [ -e "${MERGE_TARGET}/${SENTINEL_FILE}" ]; then
        log "union healthy (sentinel visible through the union)"
    else
        log "union healthy; sentinel written to underlying dir (not yet visible through union)"
    fi
else
    log "WARN: could not write sentinel (${SENTINEL_DIR}/${SENTINEL_FILE}): ${touch_err:-unknown error}; union health = mountpoint + readable listing"
fi

wait "${MERGERFS_PID}"
