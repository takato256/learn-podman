#!/usr/bin/env bash
# Run on a CONNECTED Rocky Linux 9 builder, using a consistent Podman user.
set -euo pipefail
umask 022
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
command -v podman >/dev/null || { echo 'Install Podman on the connected builder first.' >&2; exit 1; }
out=${1:-"$PWD/dist"}
mkdir -p -- "$out"
out=$(realpath -- "$out")
image=localhost/podman-lab/base:1
podman build --format docker --pull=always -t "$image" -f image/Containerfile image
podman run --rm --pull=never --network=none "$image" python3 -c 'import sqlite3; print(sqlite3.sqlite_version)'
# Write to a temporary directory on the same filesystem, then publish.
tmp=$(mktemp -d "$out/.build.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
podman save --format docker-archive -o "$tmp/base.tar" "$image"
{
    printf 'architecture=%s\n' "$(uname -m)"
    printf 'image=%s\n' "$image"
    printf 'image_id=%s\n' "$(podman image inspect --format '{{.Id}}' "$image")"
    printf 'created_utc=%s\n' "$(date -u +%FT%TZ)"
    podman --version
} > "$tmp/build-info.txt"
(cd "$tmp" && sha256sum base.tar build-info.txt > SHA256SUMS)
for f in base.tar build-info.txt SHA256SUMS; do mv -f -- "$tmp/$f" "$out/$f"; done
printf 'Transfer these three files to the offline VM: %s\n' "$out"
