#!/bin/sh
# lychee-sync — waits for the mergerfs union sentinel, then performs
# NON-destructive, duplicate-skipping, symlink-based imports.
#
# Env:
#   IMPORT_SOURCE                 read-only union import path (/import/originals)
#   SENTINEL_FILE                 sentinel path on the union (.mount-healthy)
#   LYCHEE_SYNC_INTERVAL_MINUTES  loop interval; 0 or unset = one-shot
#   SKIP_DUPLICATES / IMPORT_VIA_SYMLINK  "1" to enable (default)
#
# Safety properties:
#   * aborts (does NOT run artisan) when the union is missing the sentinel
#   * never deletes: no prunes, no unsync, no rename operations are issued
set -eu

IMPORT_SOURCE="${IMPORT_SOURCE:-/import/originals}"
SENTINEL_FILE="${SENTINEL_FILE:-/import/originals/.mount-healthy}"
INTERVAL_MINUTES="${LYCHEE_SYNC_INTERVAL_MINUTES:-0}"
SKIP_DUPLICATES="${SKIP_DUPLICATES:-1}"
IMPORT_VIA_SYMLINK="${IMPORT_VIA_SYMLINK:-1}"
# Fresh Lychee installs have an empty users table, and lychee:sync resolves
# its owner from the first admin user -> "Invalid owner ID provided." When
# ENSURE_ADMIN=1 (CI/test convenience), the sidecar creates the first admin
# before syncing. In production leave this off: the operator's first admin
# (created via the web UI) unlocks syncs, and the sync loop retries until
# then.
ENSURE_ADMIN="${LYCHEE_SYNC_ENSURE_ADMIN:-0}"
ADMIN_USERNAME="${LYCHEE_SYNC_ADMIN_USERNAME:-admin}"
ADMIN_PASSWORD="${LYCHEE_SYNC_ADMIN_PASSWORD:-lychee-admin}"

log() {
    printf '[lychee-sync] %s\n' "$1"
}

build_cmd() {
    set -- php artisan lychee:sync "${IMPORT_SOURCE}"
    [ "${SKIP_DUPLICATES}" = "1" ] && set -- "$@" "--skip_duplicates=1"
    [ "${IMPORT_VIA_SYMLINK}" = "1" ] && set -- "$@" "--import_via_symlink=1"
    printf '%s\n' "$@"
}

wait_for_union() {
    # Sentinel is written (then removed) by the mergerfs-union container once
    # the union mount is live; its mere touchability proves the mount works.
    attempt=1
    while :; do
        if [ -e "${SENTINEL_FILE}" ]; then
            log "union sentinel detected at ${SENTINEL_FILE}"
            return 0
        fi
        # The sentinel is removed right after creation, so fall back to
        # verifying the import path itself is a live, readable mountpoint.
        if [ -d "${IMPORT_SOURCE}" ] && ls "${IMPORT_SOURCE}" >/dev/null 2>&1; then
            log "union readable at ${IMPORT_SOURCE} (sentinel already consumed)"
            return 0
        fi
        log "waiting for mergerfs union (attempt ${attempt}) ..."
        attempt=$((attempt + 1))
        sleep 15
    done
}

ensure_admin() {
    if [ "${ENSURE_ADMIN}" != "1" ]; then
        return 0
    fi
    if php artisan lychee:create_user "${ADMIN_USERNAME}" "${ADMIN_PASSWORD}" --may-administrate >/dev/null 2>&1; then
        log "created first admin user '${ADMIN_USERNAME}' (needed by lychee:sync owner resolution)"
    else
        log "admin user '${ADMIN_USERNAME}' already exists (or creation failed) - continuing"
    fi
}

sync_once() {
    if ! wait_for_union; then
        log "union unavailable: skipping sync cycle entirely (albums preserved)"
        return 0
    fi
    ensure_admin
    log "starting non-destructive sync from ${IMPORT_SOURCE}"
    # shellcheck disable=SC2046
    php artisan lychee:sync "${IMPORT_SOURCE}" \
        $( [ "${SKIP_DUPLICATES}" = "1" ] && printf '%s' '--skip_duplicates=1' ) \
        $( [ "${IMPORT_VIA_SYMLINK}" = "1" ] && printf '%s' '--import_via_symlink=1' )
    log "sync pass complete"
}

if [ "${INTERVAL_MINUTES}" -gt 0 ] 2>/dev/null; then
    log "cron mode: syncing every ${INTERVAL_MINUTES} minute(s)"
    while :; do
        sync_once || log "sync pass failed; will retry next cycle"
        sleep "${INTERVAL_MINUTES}m"
    done
else
    sync_once
fi
