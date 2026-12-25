#!/usr/bin/env bash
# =============================================================================
# tests/deploy-test/scripts/smoke.sh — assertions for the CI deploy test.
#
# Runs with whatever `docker compose` client is on PATH (the podman job points
# DOCKER_HOST at the rootful podman socket, so this script is engine-agnostic).
#
# Hard checks (failure = red CI):
#   1. every service container is running
#   2. mergerfs-union reports healthy (implies rclone mount + union up)
#   3. the union is a live mountpoint on the HOST (rshared propagation works)
#   4. seeded MinIO objects are visible through the union
#   5. the union refuses writes (ro + category.create=erofs)
#   6. Lychee answers HTTP 200 on its test port
#   7. PiGallery2 answers on its test port
#   8. lychee-sync performed a non-destructive import (symlinks appear)
#   9. MariaDB answers SELECT 1; Redis answers PING -> PONG (cache live)
#
# Soft checks (warning only, reported but not fatal):
#   A. remount propagation: restarting the rclone mounter must NOT require
#      restarting the gallery apps (rshared/rslave contract).
# =============================================================================
set -euo pipefail

COMPOSE_FILE="${COMPOSE_FILE:-tests/deploy-test/docker-compose.deploy-test.yml}"
TIMEOUT="${SMOKE_TIMEOUT:-300}"
ALL_SERVICES=(s3-server rclone-s3 mergerfs lychee-db lychee-redis lychee lychee-sync pigallery2)

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
MOUNTS_DIR="${REPO_ROOT}/mounts"
SYM_DIR="${REPO_ROOT}/tests/deploy-test/lychee/sym"

dc() { docker compose -f "${COMPOSE_FILE}" "$@"; }
log() { printf '[deploy-test] %s\n' "$1"; }
fail() { printf '[deploy-test] FAIL: %s\n' "$1" >&2; exit 1; }
warn() { printf '[deploy-test] WARN: %s\n' "$1" >&2; }

svc_state() { # svc_state <service> <expected-state>
    dc ps --format '{{.Service}} {{.State}}' | awk -v s="$1" '$1 == s {print $2}' | grep -qx "$2"
}
svc_healthy() { # svc_healthy <service>
    dc ps --format '{{.Service}} {{.Health}}' | awk -v s="$1" '$1 == s {print $2}' | grep -qx "healthy"
}

# wait_until <description> <command...> — poll every 5s up to TIMEOUT
wait_until() {
    local desc="$1"; shift
    local waited=0
    until "$@" >/dev/null 2>&1; do
        if (( waited >= TIMEOUT )); then
            dc ps || true
            fail "timeout (${TIMEOUT}s) waiting for: ${desc}"
        fi
        sleep 5
        waited=$((waited + 5))
    done
    log "OK: ${desc} (${waited}s)"
}

# --- 1. containers running ----------------------------------------------------
for svc in "${ALL_SERVICES[@]}"; do
    wait_until "container running: ${svc}" svc_state "${svc}" running
done

# --- 2. mergerfs healthy (gates: minio healthy, rclone mount healthy) ---------
wait_until "mergerfs-union healthy" svc_healthy mergerfs

# --- 3/4. union visible on the HOST with seeded content ------------------------
wait_until "union is a host mountpoint" mountpoint -q "${MOUNTS_DIR}/merged"
wait_until "seeded objects visible through the union" \
    bash -c "ls '${MOUNTS_DIR}/merged/test-library' 2>/dev/null | grep -q 'test-image-.*\\.jpg'"
log "OK: union exposes seeded objects ($(ls "${MOUNTS_DIR}/merged/test-library" | wc -l) files)"

# --- 5. union must refuse writes ------------------------------------------------
if touch "${MOUNTS_DIR}/merged/.write-probe" 2>/dev/null; then
    rm -f "${MOUNTS_DIR}/merged/.write-probe" 2>/dev/null || true
    fail "union accepted a write — read-only contract violated"
fi
log "OK: union refuses writes (ro + category.create=erofs)"

# --- 6. Lychee HTTP -------------------------------------------------------------
wait_until "lychee answers HTTP 200" \
    bash -c "curl -sf -o /dev/null http://localhost:8080/"
log "OK: lychee app reachable"

# --- 7. PiGallery2 HTTP ----------------------------------------------------------
code="$(curl -s -o /dev/null -w '%{http_code}' http://localhost:3001/ || true)"
case "${code}" in
    2*|3*) log "OK: pigallery2 reachable (HTTP ${code})" ;;
    *)     fail "pigallery2 returned HTTP ${code}" ;;
esac

# --- 8. lychee-sync performed the symlink import ---------------------------------
wait_until "lychee-sync created symlinks in scratch" \
    bash -c "ls -A '${SYM_DIR}' 2>/dev/null | grep -q ."
log "OK: non-destructive symlink import present ($(ls -A "${SYM_DIR}" | wc -l) entries)"

# --- 9. database + cache pair -----------------------------------------------------
wait_until "mariadb answers SELECT 1" \
    dc exec -T lychee-db mariadb -ulychee -pdeploytest_lychee_db lychee -e "SELECT 1;"
redis_reply="$(dc exec -T lychee-redis redis-cli ping 2>/dev/null || true)"
[ "${redis_reply}" = "PONG" ] || fail "redis cache did not answer PING (got: ${redis_reply:-<none>})"
log "OK: mariadb reachable and redis cache answers PONG"

# --- A. (soft) remount propagation without app restarts ---------------------------
log "soft check: restarting rclone mounter to simulate a cloud reconnect..."
dc restart rclone-s3 >/dev/null 2>&1 || true
prop_ok="false"
for _ in $(seq 1 24); do   # up to 120s
    if ls "${MOUNTS_DIR}/merged/test-library" >/dev/null 2>&1; then
        prop_ok="true"; break
    fi
    sleep 5
done
if [ "${prop_ok}" = "true" ]; then
    log "OK: union content survived a mounter restart (propagation verified)"
else
    warn "union content not visible within 120s after mounter restart; check rshared/rslave propagation on the target host"
fi

log "ALL HARD CHECKS PASSED"
