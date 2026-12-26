#!/usr/bin/env bash
set -euo pipefail

: "${OLD_IMAGE:?a relay image built from the old line}" "${NEW_IMAGE:?a relay image built from this branch}"
: "${OLD_ZAFE:?the zafe CLI of the old line}" "${NEW_ZAFE:?the zafe CLI of this branch}"
: "${ZAFE_SERVER:?a lightwalletd for the new CLI}"
export ZAFE_SERVER

ROOT=$(cd "$(dirname "$0")/.." && pwd)
LAB=$(mktemp -d "$HOME/.cache/zafe-two-servers.XXXXXX")
CADDY=$(sed -n 's/^ *image: \(caddy:.*\)/\1/p' "$ROOT/infra/relay/vps/compose.yml")
STORE_IMAGE=motoserver/moto:5.1.0
REPO=127.0.0.1:28500
TLS=28443
EDGE=$LAB/zafe-relay

step() { printf '\n== %s\n' "$*"; }
fail() {
  echo "FAILED: $*" >&2
  for c in zafelab-shim zafe-relay-caddy-1; do docker logs --tail 5 "$c" >&2 2>&1 || true; done
  exit 1
}
same() { [[ "$2" == "$3" ]] || fail "$1: got '$2', want '$3'"; echo "$1: $2"; }
refuses() {
  local want=$1 got
  shift
  if got=$("$@" 2>&1 </dev/null); then fail "not refused: $*"; fi
  grep -qiE "$want" <<<"$got" || fail "refused with '$got', want '$want'"
  echo "refused: $(grep -iE "$want" <<<"$got" | tail -1)"
}
edge() { (cd "$EDGE" && docker compose "$@"); }
old_server() {
  local net=$1
  shift
  SUDO_USER=zafe-$net SSH_ORIGINAL_COMMAND="$*" bash "$LAB/zafe-deploy" "$net"
}
ci() {
  local net=$1
  shift
  SUDO_USER=zafe-bonsai-$net SSH_ORIGINAL_COMMAND="$*" bash "$LAB/zafe-bonsai-tool" "$net"
}
operator() { bash "$LAB/zafe-bonsai-tool" "$@"; }
push() {
  docker tag "$1" "$REPO/$2"
  docker push -q "$REPO/$2" >/dev/null
  docker inspect -f '{{range .RepoDigests}}{{println .}}{{end}}' "$REPO/$2" | sed -n "s#^$REPO/${2%%:*}@##p" | head -1
}

CONTAINERS=(
  zafe-relay-caddy-1 zafe-relay-relay-testnet-1 zafe-relay-backup-testnet-1 zafe-relay-relay-mainnet-1
  zafe-relay-backup-mainnet-1 zafe-relay-litestream-mainnet-1 zafe-relay-restore-mainnet-1
  zafe-bonsai-testnet-bonsai-1 zafe-bonsai-testnet-backup-1 zafe-bonsai-mainnet-bonsai-1
  zafe-bonsai-mainnet-backup-1 zafe-bonsai-mainnet-litestream-1 zafe-bonsai-mainnet-restore-1
  zafelab-registry zafelab-shim zafelab-replica zafelab-small zafelab-accounts
)
VOLUMES=(
  zafe-relay_caddy-data zafe-relay_caddy-config zafe-relay_relay-testnet-data
  zafe-relay_relay-mainnet-data zafelab-small
)
NETWORKS=(zafe-relay_relay zafe-relay_mainnet zafe-bonsai-testnet zafe-bonsai-mainnet)
IMAGES=(
  "$REPO/zafe-relay:1" "$REPO/zafe-relay:wrong" "$REPO/zafe-relay-bonsai:1" "$REPO/zafe-relay-bonsai:wrong"
  "$REPO/zafe-relay-bonsai:next" "$REPO/zafe-relay-bonsai:broken" zafelab-next:1 zafelab-broken:1 zafelab-accounts:1
)

for c in "${CONTAINERS[@]}"; do
  if docker container inspect "$c" >/dev/null 2>&1; then fail "a container called $c exists already"; fi
done
for v in "${VOLUMES[@]}"; do
  if docker volume inspect "$v" >/dev/null 2>&1; then fail "a volume called $v exists already"; fi
done

cleanup() {
  touch "$LAB/stop"
  kill $(jobs -p) 2>/dev/null || true
  docker rm -f -v "${CONTAINERS[@]}" >/dev/null 2>&1 || true
  docker volume rm "${VOLUMES[@]}" >/dev/null 2>&1 || true
  docker network rm "${NETWORKS[@]}" >/dev/null 2>&1 || true
  docker rmi "${IMAGES[@]}" >/dev/null 2>&1 || true
  docker run --rm -v "$LAB:/lab" --entrypoint /bin/chown "$NEW_IMAGE" -R "$(id -u):$(id -g)" /lab || true
  rm -r "$LAB"
}
trap cleanup EXIT
free=$(df --output=avail -BG "$LAB" | tail -1 | tr -dc 0-9)
[[ "$free" -ge 6 ]] || fail "$free GB of disk free: this builds three small images and wants 6"

mkdir "$LAB/bin"
printf '#!/bin/bash\nfor word in "$@"; do [ "$word" != prune ] || { echo "the lab never prunes" >&2; exit 0; }; done\nexec %s "$@"\n' \
  "$(command -v docker)" >"$LAB/bin/docker"
chmod 755 "$LAB/bin/docker"
PATH=$LAB/bin:$PATH
same "prune in this script" "$(docker image prune 2>&1)" "the lab never prunes"

step "a registry"
docker run -d --name zafelab-registry -p "$REPO:5000" registry:2 >/dev/null
sleep 2
OLD=$(push "$OLD_IMAGE" zafe-relay:1)
NEW=$(push "$NEW_IMAGE" zafe-relay-bonsai:1)
NEW_AS_OLD=$(push "$NEW_IMAGE" zafe-relay:wrong)
OLD_AS_NEW=$(push "$OLD_IMAGE" zafe-relay-bonsai:wrong)
docker build -q -t zafelab-next:1 --label cash.zafe.line=bonsai --label next=1 - <<<"FROM $NEW_IMAGE" >/dev/null
NEXT=$(push zafelab-next:1 zafe-relay-bonsai:next)
docker build -q -t zafelab-broken:1 --label cash.zafe.line=bonsai - >/dev/null <<D
FROM $NEW_IMAGE
RUN printf '#!/bin/sh\n[ "\$ZAFE_RELAY_DB" = :memory: ] && exec /usr/local/bin/zafe-relay\nsqlite3 /data/relay.sqlite "PRAGMA user_version = 99"\nexit 1\n' >/usr/local/bin/entrypoint.sh
D
BROKEN=$(push zafelab-broken:1 zafe-relay-bonsai:broken)
step "the old server, from the old line's own files"
mkdir -p "$EDGE" "$LAB/old-backups"
cp -R "$ROOT/infra/relay/vps/." "$EDGE/"
install -d "$EDGE/caddy/mainnet"
cp "$EDGE/mainnet/relay.caddy" "$EDGE/caddy/mainnet/"
sed -i "s#/var/backups/zafe-relay#$LAB/old-backups#" "$EDGE/compose.yml" "$EDGE/deploy.sh"
cat >"$EDGE/compose.override.yml" <<Y
services:
  caddy:
    ports: !override ["127.0.0.1:$TLS:443"]
Y
printf "LITESTREAM_ACCESS_KEY_ID='oldoldold'\nLITESTREAM_SECRET_ACCESS_KEY='oldoldoldold'\nLITESTREAM_BUCKET='old'\nLITESTREAM_ENDPOINT='http://replica:9000'\nLITESTREAM_REGION='auto'\n" >"$EDGE/litestream.env"
sed -i '/^docker image prune/d' "$EDGE/deploy.sh"
printf 'TESTNET_DOMAIN=testnet.old.localhost\nMAINNET_DOMAIN=old.localhost\napp=%s\nimage_repo=%s\n' \
  "$EDGE" "$REPO/zafe-relay" >"$LAB/zafe-deploy.conf"
sed -e '/must run through sudo/d' -e "s#/etc/zafe-deploy.conf#$LAB/zafe-deploy.conf#g" \
  -e "s#/var/lock#$LAB#" "$ROOT/infra/relay/vps/zafe-deploy" >"$LAB/zafe-deploy"
old_server testnet "deploy $OLD testnet.old.localhost" </dev/null 2>&1 | tail -1
docker run -d --name zafelab-replica --network zafe-relay_mainnet --network-alias replica \
  -e MOTO_PORT=9000 "$STORE_IMAGE" >/dev/null
in_replica() {
  docker exec zafelab-replica python3 -c "import urllib.request as u; print(u.urlopen(u.Request('http://127.0.0.1:9000/$2', method='$1')).read().decode())"
}
for _ in $(seq 20); do in_replica GET '' >/dev/null 2>&1 && break; sleep 1; done
in_replica PUT old >/dev/null
in_replica PUT new >/dev/null
docker network connect --alias replica zafe-bonsai-mainnet zafelab-replica
bash "$EDGE/deploy.sh" mainnet "$REPO/zafe-relay@$OLD" old.localhost </dev/null 2>&1 | tail -1

printf '%s\n' '(to) {' '	reverse_proxy https://caddy {' '		header_up Host {args[0]}' '		transport http {' \
  '			tls_server_name {args[0]}' '			tls_insecure_skip_verify' '		}' '	}' '}' \
  ':8001 {' '	import to testnet.old.localhost' '}' ':8002 {' '	import to old.localhost' '}' \
  ':8003 {' '	import to testnet.new.localhost' '}' ':8004 {' '	import to new.localhost' '}' >"$LAB/shim"
docker run -d --name zafelab-shim --network zafe-relay_relay -p 127.0.0.1:28001-28004:8001-8004 \
  -v "$LAB/shim:/etc/caddy/Caddyfile:ro" "$CADDY" >/dev/null
OLD_TEST=http://127.0.0.1:28001 OLD_MAIN=http://127.0.0.1:28002
NEW_TEST=http://127.0.0.1:28003 NEW_MAIN=http://127.0.0.1:28004
api() { curl -fsS --retry 20 --retry-delay 1 --retry-all-errors "$1/v1/info" 2>/dev/null | jq .versions.relay_api; }
same "old testnet answers relay API" "$(api $OLD_TEST)" 2
same "old mainnet answers relay API" "$(api $OLD_MAIN)" 2

o() { local who=$1 url=$2; shift 2; ZAFE_RELAY=$url "$OLD_ZAFE" --home "$LAB/clients/old-$who" "$@"; }
declare -A NAME=([$NEW_TEST]=https://testnet.new.localhost [$NEW_MAIN]=https://new.localhost)
n() {
  local who=$1 url=$2 name=${NAME[$2]:-$2}
  shift 2
  ZAFE_RELAY=$name ZAFE_RELAY_ALIAS="$name=$url" "$NEW_ZAFE" --home "$LAB/clients/new-$who" "$@"
}
mkdir -p "$LAB/clients"

old_vault() {
  local url=$1 tag=$2 invite words who
  local pids=()
  for who in A B; do o "$tag$who" "$url" init >/dev/null; done
  invite=$(o "${tag}A" "$url" vault create --name "Old $tag" --threshold 2 --members 2)
  o "${tag}B" "$url" vault join "$invite" >/dev/null
  o "${tag}A" "$url" vault seal >/dev/null
  for who in A B; do o "$tag$who" "$url" vault members --wait >"$LAB/words-$who" & pids+=($!); done
  for pid in "${pids[@]}"; do wait "$pid"; done
  words=$(sed -n 's/^safety words: //p' "$LAB/words-A")
  o "${tag}A" "$url" vault keygen --safety-number "$words" --birthday 2 >/dev/null & pids=($!)
  o "${tag}B" "$url" vault keygen --safety-number "$words" >/dev/null & pids+=($!)
  for pid in "${pids[@]}"; do wait "$pid"; done
}
old_works() { o "$2" "$1" proposals >/dev/null && echo "the old client reads its vault on $1"; }

new_vault() {
  local url=$1 tag=$2 invite words who
  local pids=()
  for who in A B; do n "$tag$who" "$url" init >/dev/null; done
  invite=$(n "${tag}A" "$url" vault create --name "New $tag" --threshold 2 --members 2)
  n "${tag}B" "$url" vault join "$invite" >/dev/null
  n "${tag}A" "$url" vault seal >/dev/null
  for who in A B; do n "$tag$who" "$url" vault members --wait >"$LAB/words-$who" & pids+=($!); done
  for pid in "${pids[@]}"; do wait "$pid"; done
  words=$(sed -n 's/^safety words: //p' "$LAB/words-A")
  pids=()
  for who in A B; do n "$tag$who" "$url" vault finish --words "$words" >/dev/null & pids+=($!); done
  for pid in "${pids[@]}"; do wait "$pid"; done
}
new_works() { n "$2" "$1" payments >/dev/null && echo "the new client reads its vault on $1"; }

step "two released-style vaults on the old server"
old_vault $OLD_TEST t
old_vault $OLD_MAIN m
old_works $OLD_TEST tA
old_works $OLD_MAIN mA

sql() { docker exec "$1" sqlite3 /data/relay.sqlite "$2"; }
vault_data() { sql "$1" .dump | grep -v '_litestream_'; }
facts() {
  local c
  for c in caddy-1 relay-testnet-1 backup-testnet-1 relay-mainnet-1 backup-mainnet-1 litestream-mainnet-1; do
    docker inspect -f '{{.Name}} {{.Id}} pid={{.State.Pid}} started={{.State.StartedAt}} restarts={{.RestartCount}}' "zafe-relay-$c"
  done
  for c in testnet mainnet; do
    vault_data "zafe-relay-relay-$c-1" >"$LAB/dump-$c.$1"
    echo "$c schema $(sql "zafe-relay-relay-$c-1" 'PRAGMA user_version') $(vault_data "zafe-relay-relay-$c-1" | sha256sum)"
  done
}
watch_old() {
  rm -f "$LAB/stop"
  python3 "$ROOT/scripts/twoservers/watch.py" $TLS testnet.old.localhost "$LAB/stop" "$LAB/seen-testnet" &
  python3 "$ROOT/scripts/twoservers/watch.py" $TLS old.localhost "$LAB/stop" "$LAB/seen-mainnet" &
  sleep 1
}
watched() {
  touch "$LAB/stop"
  wait
  local c
  for c in testnet mainnet; do
    echo "old $c meanwhile: $(cat "$LAB/seen-$c")"
    same "failed requests on old $c" "$(jq .failed "$LAB/seen-$c")" 0
    same "20-second requests cut off on old $c" "$(jq .held_failed "$LAB/seen-$c")" 0
  done
}

step "the one-time setup, accounts and keys, in a container of its own (no Docker, mounts only recorded)"
docker build -q -t zafelab-accounts:1 - >/dev/null <<'D'
FROM debian:13
RUN apt-get update -q && apt-get install -y -q --no-install-recommends sudo jq openssh-server openssh-client e2fsprogs >/dev/null \
  && mkdir -p /run/sshd \
  && printf '#!/bin/sh\n' >/usr/bin/docker && printf '#!/bin/sh\necho "mount $*" >>/mounts\n' >/usr/local/bin/mount \
  && printf '#!/bin/sh\ngrep -q " $2$" /mounts 2>/dev/null\n' >/usr/local/bin/mountpoint \
  && chmod 755 /usr/bin/docker /usr/local/bin/mount /usr/local/bin/mountpoint
CMD ["/usr/sbin/sshd", "-D", "-e"]
D
docker run -d --name zafelab-accounts -v "$ROOT/infra/relay:/src:ro" zafelab-accounts:1 >/dev/null
inside() { docker exec -i zafelab-accounts "$@"; }
setup() { inside bash /setup/bonsai/bootstrap.sh "$@"; }
inside bash -s <<'H'
set -e
cp -R /src /setup
sed -i -e 's/{gib}G"/{gib}M"/' -e 's/^FREE_AFTER_GIB=10$/FREE_AFTER_GIB=1/' /setup/bonsai/bootstrap.sh
install -m755 /src/vps/zafe-deploy /usr/local/sbin/zafe-deploy
printf 'TESTNET_DOMAIN=testnet.old.localhost\nMAINNET_DOMAIN=old.localhost\n' >/etc/zafe-deploy.conf
for u in old-testnet old-mainnet new-testnet new-mainnet; do ssh-keygen -q -t ed25519 -N '' -C "$u" -f "/$u"; done
eval "$(sed -n '/^setup_user() {/,/^}/p' /src/vps/bootstrap.sh)"
setup_user testnet "$(cat /old-testnet.pub)"
setup_user mainnet "$(cat /old-mainnet.pub)"
H
KEYS=("$(inside cat /new-testnet.pub)" "$(inside cat /new-mainnet.pub)")
refuses "placeholder" setup "${KEYS[@]}"
inside sh -c 'echo old.localhost >/setup/bonsai/name.txt'
refuses "old server's name" setup "${KEYS[@]}"
inside sh -c 'echo new.localhost >/setup/bonsai/name.txt'
refuses "already deploys the old" setup "$(inside cat /old-testnet.pub)" "${KEYS[1]}"
refuses "two different keys" setup "${KEYS[0]}" "${KEYS[0]}"
setup "${KEYS[@]}"
setup
same "disks in fstab" "$(inside grep -c /var/lib/zafe-bonsai /etc/fstab)" 2
same "mounts asked for" "$(inside sort -u /mounts | wc -l)" 2
by_key() {
  inside ssh -q -F /dev/null -i "/$1" -o IdentitiesOnly=yes -o StrictHostKeyChecking=no \
    -o UserKnownHostsFile=/dev/null "$2@127.0.0.1" "$3"
}
D0=sha256:$(printf '0%.0s' $(seq 64))
refuses "Caddy is not running" by_key new-testnet zafe-bonsai-testnet "deploy $D0"
refuses "unknown command" by_key new-testnet zafe-bonsai-testnet "bash"
refuses "bad command" by_key new-testnet zafe-bonsai-testnet "deploy $D0; id"
refuses "bad digest" by_key new-testnet zafe-bonsai-testnet "deploy latest"
refuses "for mainnet" by_key new-testnet zafe-bonsai-testnet "check $D0 0"
refuses "for an operator" by_key new-testnet zafe-bonsai-testnet "stop"
refuses "only mainnet" by_key new-testnet zafe-bonsai-testnet "secrets litestream"
if by_key new-testnet zafe-bonsai-mainnet "deploy $D0 0" >/dev/null 2>&1; then fail "the testnet key opened mainnet"; fi
if by_key new-testnet zafe-testnet "deploy $D0 testnet.old.localhost" >/dev/null 2>&1; then fail "a new key opened the old server"; fi
if inside sudo -u zafe-bonsai-testnet sudo -n /usr/local/sbin/zafe-deploy testnet >/dev/null 2>&1; then fail "sudo reaches the old wrapper"; fi
if inside sudo -u zafe-bonsai-testnet sudo -n /usr/local/sbin/zafe-bonsai testnet stop >/dev/null 2>&1; then fail "sudo takes extra words"; fi
echo "each key reaches its own network of its own server and nothing else"
docker rm -f -v zafelab-accounts >/dev/null

step "the new server's files, for the Docker run"
mkdir -p "$LAB/zafe-bonsai/testnet" "$LAB/zafe-bonsai/mainnet" "$LAB/disks/testnet" "$LAB/disks/mainnet"
(cd "$ROOT/infra/relay/bonsai" && cp compose.yml litestream.yml site.caddy testnet.env mainnet.env backup.sh "$LAB/zafe-bonsai/")
printf 'SERVER_NAME=new.localhost\nAPP=%s\nSTORES=%s\nEDGE=%s\nIMAGE_REPO=%s\n' \
  "$LAB/zafe-bonsai" "$LAB/disks" "$EDGE" "$REPO/zafe-relay-bonsai" >"$LAB/zafe-bonsai.conf"
sed -e '/must run through sudo/d' -e '/^ *docker image prune/d' -e "s#/etc/zafe-bonsai.conf#$LAB/zafe-bonsai.conf#g" \
  -e "s#/var/lock#$LAB#" "$ROOT/infra/relay/bonsai/zafe-bonsai" >"$LAB/zafe-bonsai-tool"
docker run --rm -v "$LAB/disks:/d" --entrypoint /bin/sh "$NEW_IMAGE" -c \
  'install -d -m700 -o 10001 -g 10001 /d/testnet/data /d/testnet/backups /d/mainnet/data /d/mainnet/backups'

step "each server refuses the other's image"
refuses "speaks relay API '2'" ci testnet "deploy $OLD_AS_NEW"
BEFORE=$(facts before)
refuses "speaks relay API '3'" old_server testnet "deploy $NEW_AS_OLD testnet.old.localhost"
same "old side after the refusals" "$(facts after | sha256sum)" "$(sha256sum <<<"$BEFORE")"

step "first deploy of the new testnet, while old clients are connected"
BEFORE=$(facts before)
watch_old
ci testnet "secrets server" </dev/null
ci testnet "deploy $NEW" </dev/null 2>&1 | tail -3
same "new testnet answers relay API" "$(api $NEW_TEST)" 3

step "first deploy of the new mainnet"
refuses "needs its Litestream" ci mainnet "deploy $NEW 0"
refuses "minimum is 24" ci mainnet "deploy $NEW 24"
OLD_BUCKET=$(cat "$EDGE/litestream.env")
if ci mainnet "secrets litestream" <<<"$OLD_BUCKET" 2>"$LAB/refused"; then fail "took the old bucket"; fi
cat "$LAB/refused"
sed -e "s/BUCKET='old'/BUCKET='new'/" "$EDGE/litestream.env" >"$LAB/litestream.new"
mv "$EDGE/litestream.env" "$EDGE/litestream.env.aside"
ci mainnet "secrets litestream" <"$LAB/litestream.new"
mv "$EDGE/litestream.env.aside" "$EDGE/litestream.env"
ci mainnet "deploy $NEW 0" </dev/null 2>&1 | tail -3
same "new mainnet answers relay API" "$(api $NEW_MAIN)" 3

step "a second deploy, then one that breaks its database"
new_vault $NEW_TEST t
new_works $NEW_TEST tA
ci testnet "deploy $NEXT" </dev/null 2>&1 | tail -1
new_works $NEW_TEST tA
SCHEMA=$(sql zafe-bonsai-testnet-bonsai-1 'PRAGMA user_version')
if ci testnet "deploy $BROKEN" </dev/null >"$LAB/broken" 2>&1; then fail "a broken image was accepted"; fi
grep -E "not healthy|putting back|back on" "$LAB/broken"
new_works $NEW_TEST tA
same "schema after going back" "$(sql zafe-bonsai-testnet-bonsai-1 'PRAGMA user_version')" "$SCHEMA"
operator testnet deploy "$NEW" </dev/null 2>&1 | tail -1
operator testnet rollback 2>&1 | tail -1
new_works $NEW_TEST tA
watched
for c in testnet mainnet; do diff "$LAB/dump-$c.before" <(vault_data "zafe-relay-relay-$c-1") | cut -c1-200 || true; done
diff <(echo "$BEFORE") <(facts after) || true
same "old side after every new deploy" "$(facts after | sha256sum)" "$(sha256sum <<<"$BEFORE")"
echo "$BEFORE" | cut -c1-150

step "each client on the wrong server"
new_vault $NEW_MAIN m
o xA $NEW_MAIN init >/dev/null
n xA $OLD_MAIN init >/dev/null
refuses "version|update|support" o xA $NEW_MAIN vault create --name Wrong --threshold 2 --members 2
refuses "version|update|support" n xA $OLD_MAIN vault create --name Wrong --threshold 2 --members 2
HELD=$(sql zafe-bonsai-mainnet-bonsai-1 'SELECT COUNT(*) FROM mailboxes')
refuses "version|update|support" o mA $NEW_MAIN --relay-alias "$OLD_MAIN=$NEW_MAIN" restore-relay
same "vaults on the new server after an old one tried to move in" "$(sql zafe-bonsai-mainnet-bonsai-1 'SELECT COUNT(*) FROM mailboxes')" "$HELD"

step "a backup of each restores"
docker exec zafe-relay-backup-mainnet-1 /bin/sh /backup.sh once
OLD_COPY=$(docker exec zafe-relay-backup-mainnet-1 sh -c 'ls -t /backups | head -1')
WAS=$(vault_data zafe-relay-relay-mainnet-1 | sha256sum)
edge stop -t 5 relay-mainnet backup-mainnet litestream-mainnet 2>/dev/null
edge run --rm --no-deps -T --entrypoint /bin/sh backup-mainnet -c 'rm -f /data/relay.sqlite*' 2>/dev/null
docker start zafe-relay-relay-mainnet-1 >/dev/null
sleep 2
refuses "." o mA $OLD_MAIN proposals
docker stop -t 5 zafe-relay-relay-mainnet-1 >/dev/null
edge run --rm --no-deps -T --entrypoint /bin/sh backup-mainnet -c \
  "rm -f /data/relay.sqlite*; gunzip -c /backups/$OLD_COPY >/data/relay.sqlite" 2>/dev/null
docker start zafe-relay-relay-mainnet-1 zafe-relay-backup-mainnet-1 zafe-relay-litestream-mainnet-1 >/dev/null
sleep 2
same "old mainnet after the restore" "$(vault_data zafe-relay-relay-mainnet-1 | sha256sum)" "$WAS"
old_works $OLD_MAIN mA

NEW_COPY=$(operator mainnet backup 2>/dev/null)
WAS=$(vault_data zafe-bonsai-mainnet-bonsai-1 | sha256sum)
sql zafe-bonsai-mainnet-bonsai-1 'DELETE FROM mailboxes; DELETE FROM members; DELETE FROM log_entries'
refuses "." n mA $NEW_MAIN payments
operator mainnet restore "$NEW_COPY" 2>&1 | tail -1
same "new mainnet after the restore" "$(vault_data zafe-bonsai-mainnet-bonsai-1 | sha256sum)" "$WAS"
new_works $NEW_MAIN mA

step "the new mainnet comes back from its replica on an empty disk"
sleep 12
docker rm -f -v zafe-bonsai-mainnet-litestream-1 zafe-bonsai-mainnet-bonsai-1 zafe-bonsai-mainnet-restore-1 >/dev/null
for bucket in old new; do in_replica GET $bucket | grep -o '<Key>[^/]*' | sort | uniq -c; done
docker run --rm -v "$LAB/disks/mainnet/data:/d" --entrypoint /bin/sh "$NEW_IMAGE" -c 'rm -rf /d/* /d/.relay*'
operator mainnet start 2>&1 | tail -1
same "vaults on the new mainnet" "$(sql zafe-bonsai-mainnet-bonsai-1 'SELECT COUNT(*) FROM mailboxes')" 1
new_works $NEW_MAIN mA

fill() {
  sql "$1" "CREATE TABLE IF NOT EXISTS filler (b BLOB);
    INSERT INTO filler SELECT zeroblob(1000) FROM generate_series(1, $2);" >/dev/null
}
step "the new testnet filled to its limit"
sed -i 's/^MAX_DB_MB=.*/MAX_DB_MB=2/' "$LAB/zafe-bonsai/testnet.env"
operator testnet deploy "$NEXT" </dev/null 2>&1 | tail -1
fill zafe-bonsai-testnet-bonsai-1 1800
refuses "full" n xA $NEW_TEST vault create --name Full --threshold 2 --members 2
o xA $OLD_TEST vault create --name Fits --threshold 2 --members 2 >/dev/null && echo "old testnet still takes a new vault"
old_works $OLD_TEST tA
old_works $OLD_MAIN mA

step "the old testnet filled to its limit"
sql zafe-bonsai-testnet-bonsai-1 'DROP TABLE filler'
sed -i 's/^MAX_DB_MB=.*/MAX_DB_MB=256/' "$LAB/zafe-bonsai/testnet.env"
operator testnet deploy "$NEXT" </dev/null 2>&1 | tail -1
echo RELAY_TESTNET_MAX_DB_MB=2 >>"$EDGE/.env"
old_server testnet "deploy $OLD testnet.old.localhost" </dev/null 2>&1 | tail -1
fill zafe-relay-relay-testnet-1 1800
rm -rf "$LAB/clients/old-xA" && o xA $OLD_TEST init >/dev/null
refuses "full" o xA $OLD_TEST vault create --name Full --threshold 2 --members 2
rm -rf "$LAB/clients/new-xA" && n xA $NEW_TEST init >/dev/null
n xA $NEW_TEST vault create --name Fits --threshold 2 --members 2 >/dev/null && echo "new testnet still takes a new vault"
new_works $NEW_TEST tA
new_works $NEW_MAIN mA

step "a create token, on for testing and off for launch"
takes_new() { rm -rf "$LAB/clients/new-xT" && n xT $NEW_TEST init >/dev/null && n xT $NEW_TEST vault create --name Token --threshold 2 --members 2; }
wants_token() { curl -fsS --retry 20 --retry-delay 1 --retry-all-errors "$NEW_TEST/v1/info" 2>/dev/null | jq .create_token; }
TOKEN=$(printf 'lab%.0s' $(seq 8))
CREATE_TOKEN=$TOKEN bash "$ROOT/infra/relay/bonsai/secrets.sh" server | ci testnet "secrets server"
ci testnet "deploy $NEXT" </dev/null 2>&1 | tail -1
same "new testnet wants a token" "$(wants_token)" true
refuses "create token" takes_new
ZAFE_CREATE_TOKEN=$TOKEN takes_new >/dev/null && echo "with the token it takes a new vault"
new_works $NEW_TEST tA
bash "$ROOT/infra/relay/bonsai/secrets.sh" server </dev/null | ci testnet "secrets server"
ci testnet "deploy $NEXT" </dev/null 2>&1 | tail -1
same "new testnet wants a token" "$(wants_token)" false
takes_new >/dev/null && echo "without one it takes a new vault again"

step "a new server whose whole disk is full"
docker volume create --driver local -o type=tmpfs -o device=tmpfs -o o=size=3m,uid=10001,gid=10001 zafelab-small >/dev/null
docker run -d --name zafelab-small --network zafe-relay_relay --user 10001:10001 -p 127.0.0.1:28005:8080 \
  -v zafelab-small:/data "$NEW_IMAGE" >/dev/null
sleep 2
docker exec zafelab-small sh -c 'head -c 4m /dev/zero >/data/junk' 2>/dev/null || true
refuses "full|storage|507" n xA http://127.0.0.1:28005 vault create --name Disk --threshold 2 --members 2
curl -s -o /dev/null -w 'its /health answers %{http_code}\n' http://127.0.0.1:28005/health
old_works $OLD_MAIN mA

step "switching the old testnet off, and on again"
edge stop relay-testnet backup-testnet 2>/dev/null
refuses "." o tA $OLD_TEST proposals
new_works $NEW_TEST tA
old_works $OLD_MAIN mA
edge start relay-testnet backup-testnet 2>/dev/null
sleep 2
old_works $OLD_TEST tA
operator testnet stop 2>&1 | tail -1
refuses "." curl -fsS --max-time 5 "$NEW_TEST/health"
old_works $OLD_TEST tA
operator testnet start 2>&1 | tail -1
new_works $NEW_TEST tA
operator testnet unpublish
refuses "." curl -fsS --max-time 5 "$NEW_TEST/health"
old_works $OLD_TEST tA
docker stats --no-stream --format '{{.Name}} {{.MemUsage}}' | grep zafe
echo
echo ok
