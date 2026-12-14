#!/usr/bin/env bash
# Builds the speaker-label helper (#190) for Apple silicon and prints where it
# is. The app runs without it on Intel Macs and macOS 13.
set -euo pipefail

package_dir="${1:?package directory required}"
scratch_dir="${2:?scratch directory required}"

swift build -c release --arch arm64 --package-path "$package_dir" --scratch-path "$scratch_dir" \
  --product quill-speakers >&2
helper="$(swift build -c release --arch arm64 --package-path "$package_dir" --scratch-path "$scratch_dir" \
  --show-bin-path)/quill-speakers"

fail() {
  printf 'Speaker helper verification failed: %s\n' "$1" >&2
  exit 1
}

[ -x "$helper" ] || fail "helper is missing: $helper"
[ "$(lipo -archs "$helper")" = "arm64" ] || fail "unexpected architectures: $(lipo -archs "$helper")"
# Everything it needs is in the helper itself or in macOS.
libraries="$(otool -L "$helper")" || fail "its libraries can't be read"
if printf '%s\n' "$libraries" | tail -n +2 | grep -vE '^[[:space:]]+(/usr/lib/|/System/Library/)' >/dev/null; then
  fail "it links a library that isn't part of macOS"
fi
minos="$(otool -l "$helper" | awk '/LC_BUILD_VERSION/ {found=1} found && $1 == "minos" {print $2; exit}')"
[ "$minos" = "14.0" ] || fail "it needs macOS $minos, not 14.0"

printf '%s\n' "$helper"
