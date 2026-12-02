#!/usr/bin/env bash
set -euo pipefail

IMAGE=localhost/podman-lab/base:1
SHARED=/opt/podman-lab
BASE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PACKAGES=(podman shadow-utils fuse-overlayfs slirp4netns openssh-server curl openssl)

fail() { echo "ERROR: $*" >&2; exit 1; }
root_only() { [[ $EUID == 0 ]] || fail 'Run with sudo'; }
rocky9() { . /etc/os-release; [[ $ID == rocky && ${VERSION_ID%%.*} == 9 ]] || fail 'Rocky Linux 9 required'; }
as_user() {
    local user=$1 uid; shift; uid=$(id -u "$user")
    (cd /; runuser -u "$user" -- env HOME="/home/$user" XDG_RUNTIME_DIR="/run/user/$uid" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" "$@") 9>&-
}


# Enable password-only SSH for managed lab accounts, not other users.
configure_lab_ssh() {
    local conf=/etc/ssh/sshd_config.d/00-podman-lab.conf
    local header='# Managed by podman-lab; password-only training accounts'
    local u uid marker n setting users=() joined tmp backup effective ok=1
    for ((n=1;n<=10;n++)); do
        printf -v u 'lab%02d' "$n"
        marker=/var/lib/podman-lab/$u.uid
        [[ -f $marker ]] || continue
        uid=$(id -u "$u") || fail "Missing managed user: $u"
        [[ $uid != 0 && $(cat "$marker") == "$uid" ]] || fail "Invalid managed user: $u"
        users+=("$u")
    done
    [[ ${#users[@]} -gt 0 ]] || fail 'No managed lab users'
    joined=$(IFS=,; echo "${users[*]}")
    install -d -m 0755 /etc/ssh/sshd_config.d
    [[ ! -L $conf ]] || fail "Refusing symlink: $conf"
    if [[ -e $conf ]]; then
        [[ -f $conf && $(head -n 1 "$conf") == "$header" ]] || fail "Unmanaged SSH config: $conf"
    fi
    tmp=$(mktemp /etc/ssh/sshd_config.d/.podman-lab.XXXXXX)
    backup=$(mktemp /etc/ssh/sshd_config.d/.podman-lab-backup.XXXXXX)
    if [[ -f $conf ]]; then cp -p -- "$conf" "$backup"; fi
    printf '%s\n' "$header" "Match User $joined" \
        '    AuthenticationMethods password' \
        '    PasswordAuthentication yes' \
        '    PubkeyAuthentication no' \
        '    KbdInteractiveAuthentication no' \
        '    PermitEmptyPasswords no' > "$tmp"
    chmod 0600 "$tmp"
    mv -f -- "$tmp" "$conf"
    if ! restorecon "$conf" || ! sshd -t; then ok=0; fi
    if ((ok)); then
        for u in "${users[@]}"; do
            if ! effective=$(sshd -T -C "user=$u,host=localhost,addr=127.0.0.1"); then ok=0; break; fi
            for setting in 'authenticationmethods password' 'passwordauthentication yes' 'pubkeyauthentication no' 'kbdinteractiveauthentication no' 'permitemptypasswords no'; do
                if ! grep -Fxq "$setting" <<< "$effective"; then
                    echo "SSH setting not effective for $u: $setting" >&2
                    ok=0; break 2
                fi
            done
        done
    fi
    if ((ok)) && systemctl reload sshd; then
        rm -f -- "$backup"
        echo "Password-only SSH configured: $joined"
    else
        if [[ -s $backup ]]; then mv -f -- "$backup" "$conf"; restorecon "$conf" || true
        else rm -f -- "$conf" "$backup"; fi
        systemctl reload sshd || true
        fail 'SSH configuration failed; previous configuration restored. Check Include/Match and local policy.'
    fi
}

# Serialize administrator operations, including removal of the state directory.
admin_lock() {
    exec 9>/run/lock/podman-lab.lock
    flock -n 9 || fail 'Another podman-lab administrator operation is running'
}

reset_all() {
    local state=/var/lib/podman-lab conf=/etc/ssh/sshd_config.d/00-podman-lab.conf
    local header='# Managed by podman-lab; password-only training accounts'
    local user uid marker i d key backup
    local -a users=() uids=()
    [[ ${1:-} == --yes && $# == 1 ]] || fail 'Deletes ALL managed lab accounts and data; use reset-all --yes'
    [[ ! -L $state && ! -L $SHARED && ! -L $conf ]] || fail 'Unexpected symlink in lab paths'
    # Validate every managed account before any destructive action.
    for ((i=1;i<=10;i++)); do
        printf -v user 'lab%02d' "$i"
        marker=$state/$user.uid
        [[ -e $marker || -L $marker ]] || continue
        [[ -f $marker && ! -L $marker ]] || fail "Invalid marker: $marker"
        uid=$(id -u "$user") || fail "Stale marker: $marker; inspect manually"
        [[ $uid =~ ^[0-9]+$ && $uid != 0 && $(cat "$marker") == "$uid" ]] || fail "Unmanaged account: $user"
        [[ $(getent passwd "$user" | cut -d: -f6) == /home/$user && ! -L /home/$user ]] || fail "Unexpected home: $user"
        if id -nG "$user" | tr ' ' '\n' | grep -Eq '^(wheel|sudo|docker)$'; then fail "Privileged account: $user"; fi
        # Never delete a separately mounted home or any nested host mount.
        if findmnt -rn -o TARGET | awk -v h="/home/$user" '$0==h || index($0,h"/")==1 {found=1} END {exit !found}'; then
            fail "Mounted filesystem under /home/$user; unmount it first"
        fi
        users+=("$user"); uids+=("$uid")
    done
    if [[ -e $conf ]]; then
        [[ -f $conf && $(head -n 1 "$conf") == "$header" ]] || fail "Unmanaged SSH config: $conf"
        sshd -t || fail 'Existing SSH configuration is invalid'
    fi
    echo "Removing managed users: ${users[*]:-(none)}"
    for i in "${!users[@]}"; do
        user=${users[i]}; uid=${uids[i]}
        echo "Resetting $user (UID $uid)"
        # Block new password logins, then end existing sessions.
        usermod -L "$user"
        usermod -s /sbin/nologin "$user"
        loginctl disable-linger "$user"
        if loginctl show-user "$user" >/dev/null 2>&1; then loginctl terminate-user "$user"; fi
        systemctl stop "user-$uid.slice"
        # Start a fresh user manager only for rootless cleanup, without an SSH login.
        systemctl start "user@$uid.service"
        if ! as_user "$user" podman system reset --force; then
            systemctl stop "user-$uid.slice" || true
            fail "Podman reset failed for $user; account is locked, rerun after investigation"
        fi
        if loginctl show-user "$user" >/dev/null 2>&1; then loginctl terminate-user "$user"; fi
        systemctl stop "user-$uid.slice"
        # userdel removes the local account, its home, and subordinate ID allocations.
        userdel -r "$user" || fail "userdel failed for $user; inspect account/home before retrying"
        # Remove only the named resource-limit drop-ins created by the old setup.
        # Do not use systemctl revert: that can remove unrelated administrator settings.
        for d in "/etc/systemd/system.control/user-$uid.slice.d" "/run/systemd/system.control/user-$uid.slice.d"; do
            for key in CPUQuota CPUQuotaPerSecUSec MemoryHigh MemoryMax TasksMax; do
                rm -f -- "$d/50-$key.conf"
            done
            if [[ -d $d ]]; then rmdir -- "$d" 2>/dev/null || true; fi
        done
        rm -f -- "$state/$user.uid"
        echo "Removed: $user"
    done
    systemctl daemon-reload
    if [[ -f $conf ]]; then
        backup=$(mktemp /etc/ssh/sshd_config.d/.podman-lab-remove.XXXXXX)
        mv -f -- "$conf" "$backup"
        if sshd -t && { ! systemctl is-active --quiet sshd || systemctl reload sshd; }; then
            rm -f -- "$backup"
        else
            mv -f -- "$backup" "$conf"; restorecon "$conf" || true
            systemctl reload sshd || true
            fail 'SSH cleanup failed; previous config restored'
        fi
    fi
    # Delete only files installed by this project, leaving unknown files intact.
    rm -f -- "$SHARED/base.tar" "$SHARED/base.tar.sha256" "$SHARED/lab.sh" "$state/setup.lock"
    if [[ -d $SHARED ]]; then rmdir -- "$SHARED" 2>/dev/null || echo "WARNING: other files remain in $SHARED"; fi
    if [[ -d $state ]]; then rmdir -- "$state" 2>/dev/null || echo "WARNING: other files remain in $state"; fi
    echo 'RESET COMPLETE: managed lab environments removed; source assets and host packages retained.'
}

case ${1:-help} in
prepare)
    root_only; rocky9
    # Internet-connected Rocky 9 (same architecture and compatible release).
    mkdir -p "$BASE/assets"
    dnf install -y podman
    podman pull docker.io/library/busybox:1.37
    podman tag docker.io/library/busybox:1.37 "$IMAGE"
    podman run --rm --pull=never "$IMAGE" sh -ec 'busybox --list | grep -x httpd'
    podman save --format docker-archive -o "$BASE/assets/base.tar" "$IMAGE"
    (cd "$BASE/assets"; sha256sum base.tar > base.tar.sha256)
    if [[ ${2:-} == all ]]; then
        dnf install -y dnf-plugins-core
        mkdir -p "$BASE/assets/rpms"
        ! compgen -G "$BASE/assets/rpms/*.rpm" >/dev/null || fail 'Use a fresh assets/rpms directory'
        dnf download --resolve --alldeps --destdir "$BASE/assets/rpms" "${PACKAGES[@]}"
        (cd "$BASE/assets/rpms"; sha256sum -- *.rpm > SHA256SUMS)
    elif [[ -n ${2:-} ]]; then fail 'Usage: prepare [all]'; fi
    echo "Assets ready: $BASE/assets"
    ;;
setup|verify)
    root_only; rocky9; admin_lock
    count=${2:-2}; [[ $count =~ ^([1-9]|10)$ ]] || fail 'Count must be 1-10'
    if [[ $1 == setup ]]; then
        [[ $# -le 2 ]] || fail 'Usage: setup [1-10]'
        echo "WARNING: closed training VM only; managed users will be assigned the shared password hoge."
        # Install local RPMs when supplied; otherwise use preinstalled Podman.
        if [[ -f $BASE/assets/rpms/SHA256SUMS ]] && ! command -v podman >/dev/null; then
            (cd "$BASE/assets/rpms"; sha256sum -c SHA256SUMS; dnf --disablerepo='*' --setopt=localpkg_gpgcheck=1 install -y ./*.rpm)
        fi
        for cmd in podman newuidmap newgidmap curl loginctl runuser sshd restorecon flock passwd chpasswd openssl; do
            command -v "$cmd" >/dev/null || fail "Missing $cmd; install dependencies first"
        done
        [[ $(stat -fc %T /sys/fs/cgroup) == cgroup2fs ]] || fail 'cgroups v2 required'
        [[ $(getenforce) == Enforcing ]] || echo 'WARNING: SELinux not enforcing'
        [[ -f $BASE/assets/base.tar && -f $BASE/assets/base.tar.sha256 ]] || fail 'Missing assets/base.tar or base.tar.sha256; run prepare on a connected Rocky 9 VM and transfer assets/'
        (cd "$BASE/assets"; sha256sum -c base.tar.sha256)
        install -d -m 0755 "$SHARED"
        install -d -m 0700 /var/lib/podman-lab
        install -m 0644 "$BASE/assets/base.tar" "$BASE/assets/base.tar.sha256" "$SHARED/"
        install -m 0755 "$BASE/lab.sh" "$SHARED/lab.sh"
        systemctl enable --now sshd
        for ((i=1;i<=count;i++)); do
            printf -v user 'lab%02d' "$i"
            marker=/var/lib/podman-lab/$user.uid
            if ! getent passwd "$user" >/dev/null; then
                useradd -m -U -s /bin/bash "$user"
                id -u "$user" > "$marker"
            fi
            uid=$(id -u "$user")
            [[ -f $marker && $(cat "$marker") == "$uid" && $uid != 0 ]] || fail "Unmanaged account: $user"
            [[ $(getent passwd "$user" | cut -d: -f6) == /home/$user ]] || fail "Unexpected home: $user"
            if id -nG "$user" | tr ' ' '\n' | grep -Eq '^(wheel|sudo|docker)$'; then fail "Privileged account: $user"; fi
            chmod 0700 "/home/$user"
            # Closed training VM only: deliberately weak shared password.
            # Set a salted SHA-512 password hash for this managed account only.
            # Do not modify the host-wide PAM password quality policy.
            hash=$(printf '%s\n' hoge | openssl passwd -6 -stdin)
            printf '%s:%s\n' "$user" "$hash" | chpasswd -e
            unset hash
            state=$(passwd -S "$user" | awk '{print $2}')
            [[ $state == P || $state == PS ]] || fail "No usable password for $user"
            # Default Rocky useradd assigns subids. Check coverage and overlaps.
            for file in /etc/subuid /etc/subgid; do
                awk -F: -v u="$user" -v uid="$uid" '
                {name[NR]=$1; a[NR]=$2+0; n[NR]=$3+0}
                END {ok=0; bad=0; for(i=1;i<=NR;i++) if(name[i]==u || name[i]==uid) {
                    if(n[i]>=65536) ok=1;
                    for(j=1;j<=NR;j++) if(i!=j && a[i]<a[j]+n[j] && a[j]<a[i]+n[i]) bad=1
                } if(!ok || bad) exit 1}' "$file" || fail "Invalid subordinate IDs: $user ($file)"
            done
            loginctl enable-linger "$user"
            systemctl start "user@$uid.service"
            systemctl set-property "user-$uid.slice" CPUQuota=100% MemoryHigh=1G MemoryMax=1536M TasksMax=512
            as_user "$user" podman image exists "$IMAGE" || as_user "$user" podman load -i "$SHARED/base.tar"
            as_user "$user" podman run --rm --pull=never "$IMAGE" echo "OK: $user"
            echo "$user: HTTP port $((18080+i))"
        done
        configure_lab_ssh
    else
        name="lab-check-$(cat /proc/sys/kernel/random/uuid)"
        users=()
        cleanup() { local u; for u in "${users[@]}"; do as_user "$u" podman rm -f -t 0 "$name" >/dev/null 2>&1 || true; as_user "$u" podman volume rm "$name" >/dev/null 2>&1 || true; done; }
        trap cleanup EXIT
        declare -A roots=()
        for ((i=1;i<=count;i++)); do
            printf -v user 'lab%02d' "$i"
            [[ -f /var/lib/podman-lab/$user.uid && $(cat "/var/lib/podman-lab/$user.uid") == "$(id -u "$user")" ]] || fail "Unmanaged account: $user"
            users+=("$user")
            [[ $(as_user "$user" podman info --format '{{.Host.Security.Rootless}}') == true ]] || fail "Not rootless: $user"
            graph=$(as_user "$user" podman info --format '{{.Store.GraphRoot}}')
            [[ ! ${roots[$graph]+x} ]] || fail 'Shared graph root'; roots[$graph]=1
            as_user "$user" podman volume create "$name" >/dev/null
            as_user "$user" podman run --rm --pull=never -v "$name:/data" "$IMAGE" sh -c 'echo "$1" > /data/index.html' sh "$user"
            as_user "$user" podman run -d --pull=never --name "$name" -p "127.0.0.1:$((18080+i)):8080" -v "$name:/www:ro" "$IMAGE" httpd -f -p 8080 -h /www >/dev/null
        done
        # Check ordinary Unix home-directory permissions across all lab accounts.
        for user in "${users[@]}"; do
            for other in "${users[@]}"; do
                [[ $user == "$other" ]] && continue
                if as_user "$user" test -x "/home/$other"; then fail "$user can traverse /home/$other"; fi
            done
            echo "PASS: $user cannot traverse other lab home directories"
        done
        # Check all web containers while they are running concurrently.
        for ((i=1;i<=count;i++)); do
            user=${users[i-1]}; result=''
            for ((j=0;j<20;j++)); do
                if result=$(curl -fsS --max-time 2 "http://127.0.0.1:$((18080+i))/" 2>/dev/null); then break; fi
                sleep 0.5
            done
            [[ $result == "$user" ]] || fail "HTTP response: $user ($result)"
            echo "PASS: $user rootless / separate storage / concurrent HTTP"
        done
        for user in "${users[@]}"; do
            as_user "$user" podman rm -f -t 0 "$name" >/dev/null
            [[ $(as_user "$user" podman run --rm --pull=never -v "$name:/data:ro" "$IMAGE" cat /data/index.html) == "$user" ]] || fail "Persistence: $user"
            echo "PASS: $user persistent volume"
        done
    fi
    ;;
reset-all)
    root_only; rocky9; admin_lock
    shift; reset_all "$@"
    ;;
reset)
    [[ $EUID != 0 && $(id -un) =~ ^lab(0[1-9]|10)$ ]] || fail 'Run as a lab user (not root)'
    [[ ${2:-} == --yes ]] || fail 'Deletes ALL your Podman data and ~/podman-lab-work; add --yes to confirm'
    (cd "$SHARED"; sha256sum -c base.tar.sha256)
    cd "$HOME"
    podman unshare rm -rf -- "$HOME/podman-lab-work"
    podman system reset --force
    podman load -i "$SHARED/base.tar"
    ;;
*) echo 'Usage: sudo ./lab.sh prepare [all] | setup [1-10] | verify [1-10] | reset-all --yes; /opt/podman-lab/lab.sh reset --yes (as lab user)' ;;
esac
