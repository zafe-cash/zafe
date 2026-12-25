#!/bin/bash
set -euo pipefail

usage='usage: bootstrap.sh ["<testnet public key>" "<mainnet public key>"]   (keys may be left out on a later run)'
testnet_key=${1:-}
mainnet_key=${2:-}
[ "$(id -u)" = 0 ] || { echo "run it with sudo" >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
[ -f /usr/local/sbin/zafe-deploy ] || { echo "set up the old server first (../vps/bootstrap.sh)" >&2; exit 1; }
for tool in docker jq mkfs.ext4 fallocate visudo; do
    command -v "$tool" >/dev/null || { echo "missing: $tool" >&2; exit 1; }
done

name=$(cat "$here/name.txt")
[[ $name =~ ^[a-z0-9-]+(\.[a-z0-9-]+)+$ ]] || { echo "bad server name in name.txt: $name" >&2; exit 1; }
case $name in
*.invalid) echo "name.txt still holds the placeholder: the owner picks the name first" >&2; exit 1 ;;
esac
old_names=$(grep -hoE '(TESTNET|MAINNET)_DOMAIN=.*' /usr/local/sbin/zafe-deploy /etc/zafe-deploy.conf 2>/dev/null | cut -d= -f2)
for new in "$name" "testnet.$name"; do
    ! grep -qxF "$new" <<<"$old_names" || { echo "$new is the old server's name" >&2; exit 1; }
done

key_re='^ssh-ed25519 [A-Za-z0-9+/=]+( [A-Za-z0-9@._-]+)?$'
if [ -n "$testnet_key$mainnet_key" ]; then
    for key in "$testnet_key" "$mainnet_key"; do
        [[ $key =~ $key_re ]] || { echo "not an ed25519 public key line: $key" >&2; echo "$usage" >&2; exit 1; }
    done
    [ "$testnet_key" != "$mainnet_key" ] || { echo "use two different keys" >&2; exit 1; }
    for key in "$testnet_key" "$mainnet_key"; do
        ! cat /home/zafe-testnet/.ssh/authorized_keys /home/zafe-mainnet/.ssh/authorized_keys 2>/dev/null |
            grep -F "$(cut -d' ' -f2 <<<"$key")" >/dev/null || { echo "that key already deploys the old server" >&2; exit 1; }
    done
fi

if [ ! -f /etc/zafe-bonsai.conf ]; then
    printf 'SERVER_NAME=\n' >/etc/zafe-bonsai.conf
fi
sed -i "s/^SERVER_NAME=.*/SERVER_NAME=$name/" /etc/zafe-bonsai.conf
APP=/opt/zafe-bonsai
STORES=/var/lib/zafe-bonsai
. /etc/zafe-bonsai.conf

install -m755 -o root -g root "$here/zafe-bonsai" /usr/local/sbin/zafe-bonsai
install -d -m755 "$APP"
install -m644 "$here/compose.yml" "$here/litestream.yml" "$here/site.caddy" "$here/testnet.env" "$here/mainnet.env" "$APP/"
install -m755 "$here/backup.sh" "$APP/"

FREE_AFTER_GIB=10

store() {
    local network=$1 gib=$2 disk=$STORES/$1.img mount=$STORES/$1 free
    install -d -m755 "$APP/$network" "$STORES" "$mount"
    if [ ! -f "$disk" ]; then
        free=$(df --output=avail -BG "$STORES" | tail -1 | tr -dc 0-9)
        [ "$free" -ge $((gib + FREE_AFTER_GIB)) ] ||
            { echo "$free GiB free: $network needs $gib and $FREE_AFTER_GIB must stay for the old server" >&2; exit 1; }
        fallocate -l "${gib}G" "$disk.new"
        chmod 600 "$disk.new"
        mkfs.ext4 -q -m 0 -F "$disk.new"
        mv "$disk.new" "$disk"
    fi
    grep -qF "$disk " /etc/fstab ||
        echo "$disk $mount ext4 loop,nofail,noatime,nodev,nosuid,noexec 0 2" >>/etc/fstab
    mountpoint -q "$mount" || mount "$mount"
    install -d -m700 -o 10001 -g 10001 "$mount/data" "$mount/backups"
}
store testnet 4
store mainnet 8

deployer() {
    local user=zafe-bonsai-$1
    id "$user" >/dev/null 2>&1 || useradd --create-home --shell /bin/bash "$user"
    passwd -l "$user" >/dev/null
    chown root:root "/home/$user"
    chmod 755 "/home/$user"
    install -d -m755 -o root -g root "/home/$user/.ssh"
    printf 'restrict,command="sudo -n /usr/local/sbin/zafe-bonsai %s" %s\n' "$1" "$2" \
        >"/home/$user/.ssh/authorized_keys"
    chown root:root "/home/$user/.ssh/authorized_keys"
    chmod 644 "/home/$user/.ssh/authorized_keys"
    cat >"/etc/sudoers.d/zafe-bonsai-$1" <<EOF
Defaults:$user env_keep += "SSH_ORIGINAL_COMMAND"
$user ALL=(root) NOPASSWD: /usr/local/sbin/zafe-bonsai $1
EOF
    chmod 440 "/etc/sudoers.d/zafe-bonsai-$1"
    visudo -cf "/etc/sudoers.d/zafe-bonsai-$1" >/dev/null
}
if [ -n "$testnet_key" ]; then
    deployer testnet "$testnet_key"
    deployer mainnet "$mainnet_key"
fi

echo "ready: testnet.$name and $name (nothing runs until the first deploy)"
