#!/usr/bin/env bash
set -euo pipefail
umask 022
[[ $EUID == 0 ]] || { echo 'Run as root.' >&2; exit 1; }
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
root=/opt/podman-offline-lab
state=/var/lib/podman-offline-lab
install -d -m 0755 "$root" "$root/media" "$root/examples" "$root/docs"
install -d -m 0700 "$state"
usage() { echo 'Usage: admin.sh stage DIST | create COUNT | key NN PUBLIC_KEY | list'; }
labname() { [[ $1 =~ ^(0?[1-9]|10)$ ]] || { echo 'Lab ID must be 1..10.' >&2; return 1; }; printf 'podlab%02d' "$((10#$1))"; }
checkuser() {
  local u=$1 uid home
  [[ -f $state/$u ]] || { echo "Not a managed user: $u" >&2; return 1; }
  uid=$(id -u "$u")
  [[ $(cat "$state/$u") == "$uid" ]] || { echo "UID mismatch: $u" >&2; return 1; }
  home=$(getent passwd "$u" | cut -d: -f6)
  [[ $home == /home/$u ]] || { echo "Unexpected home: $u" >&2; return 1; }
}
subids() {
  local u=$1 f
  for f in /etc/subuid /etc/subgid; do
    awk -F: -v u="$u" '$1==u && $3>=65536 {ok=1} END{exit !ok}' "$f" || { echo "Missing subordinate range: $u $f" >&2; return 1; }
  done
}
case ${1:-} in
  stage)
    [[ $# == 2 ]] || { usage; exit 1; }
    src=$(realpath -- "$2")
    tmp=$(mktemp -d "$root/.stage.XXXXXX")
    trap 'rm -rf -- "$tmp"' EXIT
    for f in base.tar build-info.txt SHA256SUMS; do install -m 0644 -- "$src/$f" "$tmp/$f"; done
    # Require exactly the expected two manifest entries, no arbitrary filenames.
    awk 'NF!=2 || length($1)!=64 || $1 ~ /[^0-9a-f]/ || ($2!="base.tar" && $2!="build-info.txt"){bad=1} {n[$2]++} END{exit (bad || NR!=2 || n["base.tar"]!=1 || n["build-info.txt"]!=1)}' "$tmp/SHA256SUMS"
    (cd "$tmp" && sha256sum -c SHA256SUMS)
    grep -Fx "architecture=$(uname -m)" "$tmp/build-info.txt" >/dev/null || { echo 'Architecture mismatch.' >&2; exit 1; }
    grep -Fx 'image=localhost/podman-lab/base:1' "$tmp/build-info.txt" >/dev/null
    for f in base.tar build-info.txt SHA256SUMS; do mv -f -- "$tmp/$f" "$root/media/$f"; done
    install -m 0644 examples/Containerfile examples/index.html examples/.containerignore "$root/examples/"
    install -m 0644 docs/EXERCISE.md docs/ANSWERS.md docs/VALIDATION.md "$root/docs/"
    install -m 0755 init-user.sh smoke-test.sh "$root/"
    echo "Staged at $root" ;;
  create)
    [[ $# == 2 && $2 =~ ^([1-9]|10)$ ]] || { usage; exit 1; }
    for ((i=1; i<=$2; i++)); do
      u=$(labname "$i")
      if id "$u" >/dev/null 2>&1; then
        checkuser "$u"
      else
        [[ ! -e /home/$u && ! -L /home/$u ]] || { echo "Existing home: $u" >&2; exit 1; }
        useradd -m -U -d "/home/$u" -s /bin/bash "$u"
        id -u "$u" > "$state/$u"
        passwd -l "$u" >/dev/null
      fi
      subids "$u"
      # User has no sudo/wheel membership; do not follow user-controlled symlinks as root.
      runuser -u "$u" -- chmod 0700 "/home/$u"
      printf '%s uid=%s\n' "$u" "$(id -u "$u")"
    done ;;
  key)
    [[ $# == 3 ]] || { usage; exit 1; }
    u=$(labname "$2"); checkuser "$u"
    # Accept a single ordinary public key; never a private key or authorized_keys options.
    awk 'NF{n++; if ($1 !~ /^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521))$/ || NF<2) bad=1} END{exit(n!=1 || bad)}' "$3" || { echo 'Expected one SSH public key.' >&2; exit 1; }
    ssh-keygen -lf "$3" >/dev/null
    # Replace the key as the target user, rather than writing through its home as root.
    runuser -u "$u" -- env HOME="/home/$u" bash -c 'umask 077; mkdir -p "$HOME/.ssh"; chmod 700 "$HOME/.ssh"; t=$(mktemp "$HOME/.ssh/.key.XXXXXX"); cat > "$t"; mv -fT "$t" "$HOME/.ssh/authorized_keys"; chmod 600 "$HOME/.ssh/authorized_keys"' < "$3"
    echo "Key installed: $u" ;;
  list)
    for f in "$state"/podlab*; do [[ -f $f ]] || continue; u=${f##*/}; checkuser "$u"; printf '%s uid=%s\n' "$u" "$(id -u "$u")"; done ;;
  *) usage; exit 1 ;;
esac
