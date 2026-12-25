#!/bin/sh
# Healthcheck: the remote is healthy only when the FUSE mountpoint is live.
set -u

MOUNT_TARGET="${MOUNT_TARGET:-/mnt/remote}"

if ! mountpoint -q "${MOUNT_TARGET}"; then
    echo "healthcheck: ${MOUNT_TARGET} is not a mountpoint" >&2
    exit 1
fi
# A stat on the mount proves the FUSE daemon actually answers.
if ! ls "${MOUNT_TARGET}" >/dev/null 2>&1; then
    echo "healthcheck: ${MOUNT_TARGET} exists but is not readable" >&2
    exit 1
fi
exit 0
