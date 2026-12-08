#!/usr/bin/env bash
set -euo pipefail
usage="usage: $0 main|test <.deb> <download base URL> <out dir>  (GNUPGHOME holds the one apt signing key)"
network="${1:?$usage}"
deb="${2:?$usage}"
base="${3:?$usage}"
out="${4:?$usage}"
case "$network" in
  main|test) ;;
  *) echo "unknown network $network" >&2; exit 2 ;;
esac
case "$base" in
  https://*) ;;
  *) echo "the download base must be https://" >&2; exit 2 ;;
esac
keys="$(gpg --list-secret-keys --with-colons | grep -c '^sec' || true)"
[ "$keys" = 1 ] || { echo "GNUPGHOME must hold exactly one secret key, found $keys" >&2; exit 1; }
name="$(basename "$deb")"
[[ "$name" =~ ^[a-z0-9.+-]+\.deb$ ]] || { echo "unexpected package file name $name" >&2; exit 1; }
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$out"
cp "$deb" "$work/$name"
(cd "$work" && apt-ftparchive packages . | sed 's|^Filename: \./|Filename: |') > "$out/Packages"
gzip -9nkf "$out/Packages"
(cd "$out" && apt-ftparchive \
  -o APT::FTPArchive::Release::Origin=Zafe \
  -o APT::FTPArchive::Release::Label=Zafe \
  -o APT::FTPArchive::Release::Suite="$network" \
  -o APT::FTPArchive::Release::Architectures=amd64 \
  -o APT::FTPArchive::Release::Description="Zafe desktop ($network)" \
  -o APT::FTPArchive::Release::ValidTime="$(( ${ZAFE_APT_VALID_DAYS:-90} * 86400 ))" \
  release .) > "$work/Release"
mv "$work/Release" "$out/Release"
gpg --batch --yes --digest-algo SHA512 --clearsign -o "$out/InRelease" "$out/Release"
gpg --batch --yes --digest-algo SHA512 --armor --detach-sign -o "$out/Release.gpg" "$out/Release"
gpg --batch --export > "$out/zafe-archive-keyring.gpg"
gpgv --keyring "$out/zafe-archive-keyring.gpg" "$out/InRelease" 2>/dev/null
printf '/desktop/%s/apt/%s %s/%s 302\n' "$network" "$name" "${base%/}" "$name" > "$out/redirects"
ls -1 "$out"
