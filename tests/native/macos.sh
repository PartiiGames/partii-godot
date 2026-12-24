#!/bin/bash
# The native tests on a Mac, headless: no window opens. From the repo's folder (needs jq):
#   tests/native/macos.sh <libpartii_godot.macos.universal.dylib>
# The library must be the one in tests/native/macos.sha256, signed by Partii's team. It's marked as downloaded
# (quarantine), as in an addon from a browser, and tested as arm64 and as x86_64 where this Mac runs both. Passes: "PASS"
# for each of the three tests, then "ALL PASS" with what was tested, exit 0. It talks to Partii's staging as a new guest,
# with the test game's publishable key that is in these tests. Only pass or fail and the checks' names are printed: no
# player, room code or other output, as the log may be public.
set -uo pipefail
[ $# = 1 ] && [ -f "$1" ] || { echo "usage: tests/native/macos.sh <dylib>"; exit 2; }
team=74874V9Z5H
zip_sha512=589ac663552253e93dc34d741bbc280f9e23e050f5cd79ec6bb8586d55114fbb71539d0e630d0af6c0f7fb4352e562a5b0666b3c7cb5d4bef9f7514fdce130ef
lib=addons/partii/bin/libpartii_godot.macos.universal.dylib
fail() { echo "FAIL: $*"; exit 1; }
command -v jq > /dev/null || fail "needs jq"

[ "$(shasum -a 256 < "$1" | cut -c1-64)" = "$(cut -c1-64 tests/native/macos.sha256)" ] || fail "not the library in tests/native/macos.sha256"
codesign --verify --strict -R="anchor apple generic and certificate leaf[subject.OU] = \"$team\"" "$1" || fail "not signed by team $team"
echo "macOS $(sw_vers -productVersion), $(uname -m); signed by team $team; $(lipo -archs "$1")"
# Apple's opinion, for information: a ticket can't be stapled to a single library, so these ask Apple.
codesign --verify --check-notarization -R=notarized "$1" 2>&1 && echo "info: codesign finds it notarized"
spctl --status 2>&1 | sed 's/^/info: /'
spctl --assess --type install -vv "$1" 2>&1 | sed 's/^/info: /'

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 2 -m 300 -o "$tmp/godot.zip" https://github.com/godotengine/godot/releases/download/4.6-stable/Godot_v4.6-stable_macos.universal.zip || fail "Godot's download"
[ "$(shasum -a 512 < "$tmp/godot.zip" | cut -c1-128)" = "$zip_sha512" ] || fail "not Godot's own zip"
ditto -x -k "$tmp/godot.zip" "$tmp/godot"
godot="$tmp/godot/Godot.app/Contents/MacOS/Godot"

mkdir -p addons/partii/bin
cp native/partii.gdextension addons/partii/
quarantine() { xattr -w com.apple.quarantine "0081;$(printf %x "$(date +%s)");Safari;$(uuidgen)" "$lib"; }
rm -f "$lib"; cp "$1" "$lib"; quarantine
export PARTII_NO_KEYCHAIN=1

# run <arch> <seconds> <more...>: Godot with a cap (exit 142); its output goes to a file, never to the log.
run() {
  local a=$1 s=$2; shift 2
  perl -e 'alarm shift; exec @ARGV' "$s" arch "-$a" "$godot" --headless --path . "$@" > "$tmp/out.txt" 2>&1
}
result() { grep -E '^PROBE \{.*"ev":"result"' "$tmp/out.txt" | tail -1 | cut -c7-; }
loaded() { result | jq -e '.checks.class == true' > /dev/null 2>&1; }
# Godot's own words about the library, and nothing else of its output.
words() { grep -Ei '^Godot Engine|godot-rust|GDExtension|dynamic library|entry point|entry symbol|code signature|dlopen' "$tmp/out.txt" | sed "s#$tmp##g; s#$PWD#.#g; s/^ */  /" | cut -c1-400 | sort -u | head -8; }

failed=0; tested=""; first=""
for a in arm64 x86_64; do
  arch "-$a" /usr/bin/true 2> /dev/null || { echo "NOT TESTED $a: this Mac doesn't run it"; continue; }
  # Godot's first import with a new native library can crash at its end (4.6, on Linux too): the next ones are fine.
  rm -rf .godot
  for _ in 1 2 3; do run "$a" 100 --import 2> /dev/null; code=$?; done
  echo "$a import: exit $code"
  for t in native/gdext_test native/autoload_test compat/old_game; do
    run "$a" 140 "res://tests/$t.tscn"; code=$?
    [ "$t" = native/gdext_test ] && words
    r=$(result)
    if [ "$code" = 0 ] && jq -e '.pass == true' <<< "$r" > /dev/null 2>&1; then echo "PASS $a $t"; continue; fi
    failed=$((failed + 1))
    no=$(jq -r '[.checks | to_entries[] | select(.value == false) | .key] | join(", ")' <<< "$r" 2> /dev/null)
    echo "FAIL $a $t: exit $code; false: ${no:-no result}"; words
  done
  tested="$tested $a"; first=${first:-$a}
done
[ -n "$tested" ] || fail "nothing was tested"
echo "quarantine after the tests: $(xattr -p com.apple.quarantine "$lib" 2>&1 | cut -d';' -f1)"

# Does this Mac look at the quarantine mark at all? A copy that Apple doesn't know must be refused with the mark and load
# without it; else the tests above say nothing about a downloaded library.
rm -f "$lib"; cp "$1" "$lib"; xattr -c "$lib"; codesign --force --sign - "$lib" 2> /dev/null; quarantine
run "$first" 60 res://tests/native/gdext_test.tscn; loaded && marked=loads || marked=refused
xattr -d com.apple.quarantine "$lib"
run "$first" 60 res://tests/native/gdext_test.tscn; loaded && plain=loads || plain=refused
rm -f "$lib"
echo "an unknown copy: with quarantine $marked, without $plain"
if [ "$marked$plain" = refusedloads ]; then q="with quarantine"; else q="quarantine NOT TESTED: this Mac doesn't check it"; fi

[ "$failed" = 0 ] || { echo "$failed failed"; exit 1; }
echo "ALL PASS:$tested; $q"
