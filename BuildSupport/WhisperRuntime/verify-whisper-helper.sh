#!/usr/bin/env bash
set -euo pipefail

helper="${1:?helper path required}"
expected_arch="${2:?expected architecture required}"

fail() {
  printf 'Native Whisper helper verification failed: %s\n' "$1" >&2
  exit 1
}

[ -x "$helper" ] || fail "helper is missing or not executable: $helper"
[ "$(stat -f %z "$helper")" -gt 0 ] || fail "helper is empty: $helper"

helper_archs="$(lipo -archs "$helper")"
case "$expected_arch" in
  universal)
    required_archs=(arm64 x86_64)
    ;;
  arm64|x86_64)
    required_archs=("$expected_arch")
    ;;
  *)
    fail "unsupported expected architecture: $expected_arch"
    ;;
esac

for required_arch in "${required_archs[@]}"; do
  case " $helper_archs " in
    *" $required_arch "*) ;;
    *) fail "missing required architecture $required_arch; found: $helper_archs" ;;
  esac

  linked_libraries="$(otool -arch "$required_arch" -L "$helper")"
  grep -F 'Metal.framework' <<<"$linked_libraries" >/dev/null \
    || fail "missing Metal.framework linkage for $required_arch"
  grep -F 'MetalKit.framework' <<<"$linked_libraries" >/dev/null \
    || fail "missing MetalKit.framework linkage for $required_arch"
  if grep -E '(@rpath/)?lib(whisper|ggml)' <<<"$linked_libraries" >/dev/null; then
    fail "helper links dynamic whisper.cpp/ggml libraries for $required_arch"
  fi

  # The helper must not require a newer macOS than the app (macOS 13).
  minos="$(otool -arch "$required_arch" -l "$helper" \
    | awk '/LC_BUILD_VERSION/ {found=1} found && $1 == "minos" {print $2; exit}')"
  [ -n "$minos" ] || fail "missing minimum macOS version for $required_arch"
  # Compare the full version so 13.3 fails on the app's 13.0 floor.
  awk -v version="$minos" 'BEGIN {
    split(version, part, ".")
    exit !(part[1] + 0 < 13 || (part[1] + 0 == 13 && part[2] + 0 == 0 && part[3] + 0 == 0))
  }' || fail "helper requires macOS $minos for $required_arch; the app supports macOS 13.0"

  symbols="$(nm -arch "$required_arch" -gU "$helper")"
  # whisper.cpp v1.9.1's ggml exports ggml_metallib_start/end; v1.9.6 embeds
  # one library per kernel module (ggml_metallib_<module>_start/end), as the
  # llama.cpp helper check already allows.
  for pattern in 'ggml_metallib(_[a-z0-9_]+)?_start' 'ggml_metallib(_[a-z0-9_]+)?_end'; do
    grep -Eq "_${pattern}\$" <<<"$symbols" \
      || fail "missing embedded Metal kernel symbol ${pattern} for $required_arch"
  done
  # Each module's library needs both its start and its end.
  while read -r module; do
    grep -Eq "_ggml_metallib${module}_end\$" <<<"$symbols" \
      || fail "embedded Metal kernel library ${module#_} has no end for $required_arch"
  done < <(sed -nE 's/.*_ggml_metallib(_[a-z0-9_]+)?_start$/\1/p' <<<"$symbols")
done

printf 'Verified Native Whisper Metal helper: %s (%s)\n' \
  "$helper" "$helper_archs"
