#!/bin/bash
# The native tests on Linux x86_64, headless: no window opens. From the repo's folder (needs curl, jq and unzip):
#   tests/native/linux.sh <libpartii_godot.linux.x86_64.so> <its sha256>
# Passes: "PASS" for each of the three, then "ALL PASS", exit 0. It talks to Partii's staging as a new guest, with the
# test game's publishable key that is in these tests. Only pass or fail and the checks' names are printed: no player,
# room code or other output, as the log may be public.
set -uo pipefail
[ $# = 2 ] && [ -f "$1" ] || { echo "usage: tests/native/linux.sh <so> <sha256>"; exit 2; }
zip_sha512=0c1bc5e8dca8f892a9a5fd0628b742f399fbd520e5f0051ecac021c0aa4ea5a8f0d237c8ed6b767b2afda7f7a4b32001118f1b04a82e335a5e35b947a1217940
fail() { echo "FAIL: $*"; exit 1; }
for c in curl jq unzip; do command -v $c > /dev/null || fail "needs $c"; done
sha256sum -c --status <<< "$2  $1" || fail "not the library that was asked for"
echo "$(. /etc/os-release && echo "$PRETTY_NAME"), $(ldd --version | sed -n 1p)"

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 2 -m 300 -o "$tmp/godot.zip" https://github.com/godotengine/godot/releases/download/4.6-stable/Godot_v4.6-stable_linux.x86_64.zip || fail "Godot's download"
sha512sum -c --status <<< "$zip_sha512  $tmp/godot.zip" || fail "not Godot's own zip"
unzip -q "$tmp/godot.zip" -d "$tmp"

mkdir -p addons/partii/bin
cp native/partii.gdextension addons/partii/
cp "$1" addons/partii/bin/libpartii_godot.linux.x86_64.so
export PARTII_NO_KEYCHAIN=1 HOME="$tmp"

# run <seconds> <more...>: Godot with a cap (exit 124); its output goes to a file, never to the log.
run() {
  local s=$1; shift
  timeout -k 5 "$s" "$tmp/Godot_v4.6-stable_linux.x86_64" --headless --path . "$@" > "$tmp/out.txt" 2>&1
}
# Godot's own words about the library, and nothing else of its output.
words() { grep -Ei '^Godot Engine|godot-rust|GDExtension|dynamic library|entry point|entry symbol|GLIBC' "$tmp/out.txt" | sed "s#$tmp##g; s#$PWD#.#g; s/^ */  /" | cut -c1-400 | sort -u | head -8; }

# Godot's first import with a new native library can crash at its end (4.6): the next ones are fine.
rm -rf .godot
for _ in 1 2 3; do run 100 --import 2> /dev/null; code=$?; done
echo "import: exit $code"
failed=0
for t in native/gdext_test native/autoload_test compat/old_game; do
  run 140 "res://tests/$t.tscn"; code=$?
  [ "$t" = native/gdext_test ] && words
  r=$(grep -E '^PROBE \{.*"ev":"result"' "$tmp/out.txt" | tail -1 | cut -c7-)
  if [ "$code" = 0 ] && jq -e '.pass == true' <<< "$r" > /dev/null 2>&1; then echo "PASS $t"; continue; fi
  failed=$((failed + 1))
  no=$(jq -r '[.checks | to_entries[] | select(.value == false) | .key] | join(", ")' <<< "$r" 2> /dev/null)
  echo "FAIL $t: exit $code; false: ${no:-no result}"; words
done
[ "$failed" = 0 ] || { echo "$failed failed"; exit 1; }
echo "ALL PASS"
