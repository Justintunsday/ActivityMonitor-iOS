#!/bin/bash
# Finalize a device IPA without repacking or modifying its signature.
# Also usable with an existing built IPA to verify packaging offline.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ( $# != 1 && $# != 2 ) || "$1" != *.ipa || ! -f "$1" || -L "$1" ]]; then
  echo 'usage: bash scripts/export-device.sh <device.ipa> [rootless.deb]' >&2
  exit 2
fi
ipa="$1"
[[ "$ipa" == /* ]] || ipa="$PWD/$ipa"
tipa="${ipa%.ipa}.tipa"
python3 Tests/package.py "$ipa"
# The TIPA is a real standalone copy, not a symbolic or hard link.
if [[ -L "$tipa" || ( -e "$tipa" && ( ! -f "$tipa" || "$tipa" -ef "$ipa" ) ) ]]; then
  echo 'TIPA destination must be an independent file' >&2
  exit 2
fi
# Stage the copy beside the destination, then rename it on the same volume.
temp="$(mktemp "$tipa.part.XXXXXX")"
trap 'rm -f "$temp"' EXIT
cp -p "$ipa" "$temp"
cmp "$ipa" "$temp"
mv -f "$temp" "$tipa"
trap - EXIT
python3 Tests/package.py "$tipa"
files=("$(basename "$tipa")" "$(basename "$ipa")")
if [[ $# == 2 ]]; then
  deb="$2"
  [[ "$deb" == /* ]] || deb="$PWD/$deb"
  if [[ "$deb" != *.deb || ! -f "$deb" || -L "$deb" || "$(dirname "$deb")" != "$(dirname "$ipa")" ]]; then
    echo 'Rootless DEB must be a regular package beside the IPA' >&2
    exit 2
  fi
  files+=("$(basename "$deb")")
fi
(cd "$(dirname "$ipa")" && shasum -a 256 "${files[@]}" | tee SHA256SUMS &&
  shasum -a 256 -c SHA256SUMS)
