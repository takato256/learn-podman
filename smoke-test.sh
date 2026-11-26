#!/usr/bin/env bash
# Dedicated disposable resources; does not touch participants' exercises.
set -euo pipefail
[[ $EUID != 0 ]] || { echo 'Run without sudo.' >&2; exit 1; }
img=localhost/podman-lab/base:1
p="poc-$(id -u)-$$"
v="$p-data"; r="$p-restored"; n="$p-net"; c="$p-web"
tmp=$(mktemp -d)
cleanup() {
  podman rm -f "$c" >/dev/null 2>&1 || true
  podman network rm "$n" >/dev/null 2>&1 || true
  podman volume rm "$v" "$r" >/dev/null 2>&1 || true
  rm -rf -- "$tmp"
}
trap cleanup EXIT
run() { podman run --rm --pull=never --network=none "$@"; }
podman volume create "$v" >/dev/null
run -v "$v:/data" "$img" python3 /opt/lab/notes.py add 'persistence-ok'
run -v "$v:/data" "$img" python3 /opt/lab/notes.py list | grep -F 'persistence-ok'
run -v "$v:/data:ro" "$img" tar -C /data -cf - . > "$tmp/backup.tar"
podman volume create "$r" >/dev/null
run -i -v "$r:/data" "$img" tar -C /data -xf - < "$tmp/backup.tar"
run -v "$r:/data" "$img" python3 /opt/lab/notes.py list | grep -F 'persistence-ok'
printf 'bind-ok\n' > "$tmp/index.html"
run -v "$tmp:/srv/web:Z,ro" "$img" cat /srv/web/index.html | grep -Fx 'bind-ok'
podman network create --internal "$n" >/dev/null
podman run -d --pull=never --network "$n" --name "$c" -v "$tmp:/srv/web:Z,ro" "$img" python3 -m http.server 8080 --bind 0.0.0.0 --directory /srv/web >/dev/null
ok=0
for attempt in {1..10}; do
  if podman run --rm --pull=never --network "$n" "$img" curl -fsS --max-time 3 "http://$c:8080/" | grep -Fx 'bind-ok'; then ok=1; break; fi
  sleep 1
done
[[ $ok == 1 ]] || { echo 'Internal network HTTP test failed.' >&2; exit 1; }
echo 'PASS: volume persistence, tar restore, bind mount, internal HTTP/DNS'
