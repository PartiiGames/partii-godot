#!/bin/bash
# Builds the native libraries for a release into dist/native/, from native/Cargo.lock.
#   tools/build-native.sh linux windows    on Linux, with cargo-zigbuild 0.25.1 and zig 0.17.1, as .github/workflows
#                                          (Linux: glibc 2.31 and later; Windows: 10 and later)
#   tools/build-native.sh macos            on a Mac: universal, macOS 11 and later, signed and notarized
# macos needs SIGN_IDENTITY ("Developer ID Application: ...") and NOTARY_PROFILE (a `notarytool store-credentials`
# profile), or ASC_KEY_PATH, ASC_KEY_ID and ASC_ISSUER_ID instead of the profile.
set -euo pipefail
cd "$(dirname "$0")/.."
[ $# -gt 0 ] || { sed -n '2,7s/^# //p' "$0"; exit 2; }
O="$PWD/dist/native"; mkdir -p "$O"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PWD/native/target}"
# No path of the building machine in the libraries.
export RUSTFLAGS="--remap-path-prefix=${CARGO_HOME:-$HOME/.cargo}=~/.cargo --remap-path-prefix=$PWD=partii-godot"
# Godot starts a library with this function, and says little when it's missing.
entry() {
  if ! grep -Eq '(^|[ _])gdext_rust_init$' <<< "$2"; then echo "$1 doesn't export gdext_rust_init: Godot can't start it"; exit 1; fi
  echo "$1 exports gdext_rust_init"
}
for what in "$@"; do
  case "$what" in
    linux)
      rustup target add x86_64-unknown-linux-gnu
      cargo zigbuild --release --locked --manifest-path native/Cargo.toml --target x86_64-unknown-linux-gnu.2.31
      cp "$CARGO_TARGET_DIR/x86_64-unknown-linux-gnu/release/libpartii_godot.so" "$O/libpartii_godot.linux.x86_64.so"
      entry "The Linux library" "$(nm -D --defined-only "$O/libpartii_godot.linux.x86_64.so")" ;;
    windows)
      rustup target add x86_64-pc-windows-gnu
      # SOURCE_DATE_EPOCH: no link time in the file, so every build of a commit is the same.
      # cargo-zigbuild leaves out rustc's list of exports, so the linker gets Godot's one from here.
      def="$PWD/dist/partii_godot.def"; printf 'EXPORTS\n    gdext_rust_init\n' > "$def"
      SOURCE_DATE_EPOCH=1 cargo-zigbuild rustc --release --locked --lib --manifest-path native/Cargo.toml \
        --target x86_64-pc-windows-gnu -- -C link-arg="$def"
      cp "$CARGO_TARGET_DIR/x86_64-pc-windows-gnu/release/partii_godot.dll" "$O/partii_godot.windows.x86_64.dll"
      entry "The Windows library" "$(objdump -p "$O/partii_godot.windows.x86_64.dll")" ;;
    macos)
      [ "$(uname)" = Darwin ] || { echo "macos builds on a Mac only"; exit 2; }
      : "${SIGN_IDENTITY:?}"
      export MACOSX_DEPLOYMENT_TARGET=11.0
      rustup target add aarch64-apple-darwin x86_64-apple-darwin
      for t in aarch64-apple-darwin x86_64-apple-darwin; do
        cargo build --release --locked --manifest-path native/Cargo.toml --target $t
      done
      L="$O/libpartii_godot.macos.universal.dylib"
      lipo -create -output "$L" "$CARGO_TARGET_DIR"/{aarch64,x86_64}-apple-darwin/release/libpartii_godot.dylib
      for a in arm64 x86_64; do entry "The Mac library ($a)" "$(nm -gU -arch $a "$L")"; done
      codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$L"
      codesign --verify --strict "$L"
      Z="$(mktemp -d)/partii-godot.zip"; ditto -c -k "$L" "$Z"
      if [ -n "${NOTARY_PROFILE:-}" ]; then as=(--keychain-profile "$NOTARY_PROFILE")
      else as=(--key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID"); fi
      xcrun notarytool submit "$Z" "${as[@]}" --wait | tee "$O/notary.txt"
      grep -q "status: Accepted" "$O/notary.txt" || { echo "Apple didn't accept it"; exit 1; } ;;
    *) echo "unknown: $what"; exit 2 ;;
  esac
done
(cd "$O" && if command -v sha256sum >/dev/null; then sha256sum *partii_godot*; else shasum -a 256 *partii_godot*; fi)
