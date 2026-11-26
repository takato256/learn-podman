#!/usr/bin/env bash
set -euo pipefail
[[ $EUID != 0 ]] || { echo 'Run as your own SSH user, without sudo.' >&2; exit 1; }
root=/opt/podman-offline-lab
image=localhost/podman-lab/base:1
[[ $(podman info --format '{{.Host.Security.Rootless}}') == true ]] || { echo 'Rootless Podman required.' >&2; exit 1; }
(cd "$root/media" && sha256sum -c SHA256SUMS)
podman load -i "$root/media/base.tar"
podman image exists "$image"
expected=$(sed -n 's/^image_id=//p' "$root/media/build-info.txt")
actual=$(podman image inspect --format '{{.Id}}' "$image")
[[ -n $expected && ${expected#sha256:} == "${actual#sha256:}" ]] || { echo 'Image ID differs from manifest.' >&2; exit 1; }
umask 077
mkdir -p "$HOME/podman-lab"
# Do not overwrite participants' existing exercise files.
for f in Containerfile index.html .containerignore; do
  if [[ ! -e $HOME/podman-lab/$f && ! -L $HOME/podman-lab/$f ]]; then
    cp -- "$root/examples/$f" "$HOME/podman-lab/$f"
  fi
done
podman run --rm --pull=never --network=none "$image" python3 -c 'import sqlite3; print(sqlite3.sqlite_version)'
echo "Ready: $HOME/podman-lab"
