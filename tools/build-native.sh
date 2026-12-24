#!/bin/bash
# Builds the native libraries for a release into dist/native/, from native/Cargo.lock.
#   tools/build-native.sh linux      on Linux, with cargo-zigbuild 0.25.1 and zig 0.17.1, as .github/workflows/linux.yml (glibc 2.31 and later)
#   tools/build-native.sh windows    on Windows, with Microsoft's C++ tools, in Git's bash (.github/workflows/windows.yml)
#   tools/build-native.sh macos      on a Mac: universal, macOS 11 and later, signed and notarized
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
      [ "${OS:-}" = Windows_NT ] || { echo "windows builds on Windows only"; exit 2; }
      rustup target add x86_64-pc-windows-msvc
      rustup component add llvm-tools
      # crt-static: players need no Visual C++ package. Brepro: no link time in the file. The assembly of aws-lc comes built.
      RUSTFLAGS="-C target-feature=+crt-static -C link-arg=/Brepro --remap-path-prefix=$(cygpath -w "${CARGO_HOME:-$HOME/.cargo}")=~/.cargo --remap-path-prefix=$(cygpath -w "$PWD")=partii-godot" \
        AWS_LC_SYS_PREBUILT_NASM=1 CARGO_TARGET_DIR="$(cygpath -w "$CARGO_TARGET_DIR")" \
        cargo build --release --locked --manifest-path native/Cargo.toml --target x86_64-pc-windows-msvc
      cp "$CARGO_TARGET_DIR/x86_64-pc-windows-msvc/release/partii_godot.dll" "$O/partii_godot.windows.x86_64.dll"
      entry "The Windows library" "$("$(cygpath -u "$(rustc --print target-libdir)")/../bin/llvm-readobj.exe" --coff-exports "$O/partii_godot.windows.x86_64.dll" | tr -d '\r')" ;;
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
