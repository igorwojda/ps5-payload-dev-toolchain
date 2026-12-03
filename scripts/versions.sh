#!/usr/bin/env bash
# The pinned versions live in two places that must stay identical:
# ps5-payload-dev-toolchain.properties and its copy in README.md (the
# ```properties block under "Add it to a project").
#
#   scripts/versions.sh get <key>            print a version from the properties file
#   scripts/versions.sh set <key> <value>    change it in both places
#   scripts/versions.sh check                fail when the two places differ
#   scripts/versions.sh latest <key>         print the newest release of
#                                            ps5PayloadDev or llvmVersion
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
props=$root/ps5-payload-dev-toolchain.properties
readme=$root/README.md

usage() {
  echo "usage: versions.sh {get <key>|set <key> <value>|check|latest <key>}" >&2
  exit 2
}

# The README block, without its list indentation.
readme_block() {
  awk '
    /^ *```properties$/ { inside = 1; indent = index($0, "`") - 1; next }
    inside && /^ *```$/ { exit }
    inside { print substr($0, indent + 1) }
  ' "$readme"
}

get() {
  sed -n "s/^$1=//p" "$props"
}

check() {
  if ! diff -u --label "$(basename "$props")" --label "README.md (properties block)" "$props" <(readme_block); then
    echo "error: README.md's properties block differs from $(basename "$props"). Change both, or run: scripts/versions.sh set <key> <value>" >&2
    exit 1
  fi
}

set_version() {
  local key=$1 value=$2 file
  [ -n "$(get "$key")" ] || { echo "error: no $key in $(basename "$props")" >&2; exit 1; }
  for file in "$props" "$readme"; do
    sed -i.bak "s/^\( *\)$key=.*/\1$key=$value/" "$file"
    rm "$file.bak"
  done
  check
}

# Only releases that are complete: the SDK's latest release (not a prerelease)
# with its tarball, and the newest LLVM release (not a prerelease) that ships a
# macOS build; not every llvm-project release has one.
latest() {
  case $1 in
    ps5PayloadDev)
      gh api repos/ps5-payload-dev/pacbrew-repo/releases/latest \
        --jq 'select(any(.assets[]; .name == "ps5-payload-dev.tar.gz")) | .tag_name'
      ;;
    llvmVersion)
      gh api 'repos/llvm/llvm-project/releases?per_page=100' --jq '
        .[] | select(.prerelease | not)
        | select(any(.assets[]; .name | test("-macOS-")))
        | .tag_name | ltrimstr("llvmorg-")' | sort -V | tail -n 1
      ;;
    *) echo "error: no lookup for $1" >&2; exit 2 ;;
  esac
}

case ${1:-} in
  get) [ $# -eq 2 ] || usage; get "$2" ;;
  set) [ $# -eq 3 ] || usage; set_version "$2" "$3" ;;
  check) [ $# -eq 1 ] || usage; check ;;
  latest) [ $# -eq 2 ] || usage; latest "$2" ;;
  *) usage ;;
esac
