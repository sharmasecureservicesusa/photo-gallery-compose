#!/bin/bash
# Healthcheck: union is healthy only when it is a live, readable mountpoint.
set -u

MERGE_TARGET="${MERGE_TARGET:-/mnt/merged}"

if ! mountpoint -q "${MERGE_TARGET}"; then
    echo "healthcheck: ${MERGE_TARGET} is not a mountpoint" >&2
    exit 1
fi
if ! ls "${MERGE_TARGET}" >/dev/null 2>&1; then
    echo "healthcheck: ${MERGE_TARGET} exists but is not readable" >&2
    exit 1
fi
exit 0
