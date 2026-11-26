#!/usr/bin/env bash
# Run as root on the dedicated OFFLINE Rocky Linux 9 VM.
set -euo pipefail
[[ $EUID == 0 ]] || { echo 'Run as root.' >&2; exit 1; }
[[ -r /etc/os-release ]] || exit 1
. /etc/os-release
[[ $ID == rocky && ${VERSION_ID%%.*} == 9 ]] || { echo 'Rocky Linux 9 required.' >&2; exit 1; }
if [[ $# -gt 1 ]]; then echo 'Usage: setup-host.sh [mounted Rocky 9 DVD directory]' >&2; exit 1; fi
pkgs=(podman fuse-overlayfs slirp4netns shadow-utils openssh-server tar gzip)
if [[ $# == 1 ]]; then
  dvd=$(realpath -- "$1")
  [[ -f $dvd/BaseOS/repodata/repomd.xml && -f $dvd/AppStream/repodata/repomd.xml ]] || { echo 'Full Rocky DVD BaseOS and AppStream required.' >&2; exit 1; }
  key=/etc/pki/rpm-gpg/RPM-GPG-KEY-Rocky-9
  [[ -f $key ]] || { echo 'Trusted Rocky 9 RPM GPG key not found.' >&2; exit 1; }
  dnf -y --disablerepo='*' \
    --repofrompath="lab-baseos,file://$dvd/BaseOS" \
    --repofrompath="lab-appstream,file://$dvd/AppStream" \
    --enablerepo=lab-baseos,lab-appstream \
    --setopt=lab-baseos.gpgcheck=1 --setopt=lab-appstream.gpgcheck=1 \
    --setopt="lab-baseos.gpgkey=file://$key" --setopt="lab-appstream.gpgkey=file://$key" \
    install "${pkgs[@]}"
else
  rpm -q "${pkgs[@]}" >/dev/null || { echo 'Packages missing. Mount the matching Rocky DVD or preinstall them; no online DNF is attempted.' >&2; exit 1; }
fi
command -v newuidmap >/dev/null && command -v newgidmap >/dev/null || { echo 'Missing subordinate ID helpers.' >&2; exit 1; }
sshd -t
systemctl enable --now sshd
podman --version
getenforce
printf 'Next: sudo ./admin.sh stage /path/to/dist\n'
