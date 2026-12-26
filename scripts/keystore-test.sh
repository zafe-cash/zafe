#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
plugin="${1:-$root/app/third_party/flutter_secure_storage}"
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
android="$(find "$sdk/platforms" -name android.jar | sort -V | tail -1)"
[ -n "$android" ] || { echo "no android.jar under $sdk/platforms" >&2; exit 2; }
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
mkdir "$out/android" "$out/classes"
find "$root/app/keystore_test/android" -name '*.java' -print0 |
  xargs -0 javac -nowarn -d "$out/android" -cp "$android"
find "$plugin/android/src/main/java" -name '*.java' ! -name FlutterSecureStoragePlugin.java -print0 |
  xargs -0 javac -nowarn -d "$out/classes" -cp "$android:$out/android"
find "$root/app/keystore_test/test" -name '*.java' -print0 |
  xargs -0 javac -nowarn -d "$out/classes" -cp "$out/android:$out/classes:$android"
java -cp "$out/android:$out/classes:$android" com.it_nomads.fluttersecurestorage.KeystoreTest
