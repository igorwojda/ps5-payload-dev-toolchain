#!/usr/bin/env bash
# The pinned versions live in two places that must stay identical:
# ps5-payload-dev-toolchain.properties and its copy in README.md (the
# ```properties block under "Add it to a project").
#
#   scripts/versions.sh get <key>            print a version from the properties file
#   scripts/versions.sh set <key> <value>    change it in both places
#   scripts/versions.sh check                fail when the two places differ
#   scripts/versions.sh latest <key>         print the newest installable release
#                                            of ps5PayloadDev or llvmVersion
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

# Only releases every machine can install: the SDK's latest release (not a
# prerelease) with its tarball, and the LLVM Homebrew offers (macOS installs
# LLVM from Homebrew, which can lag llvm-project by a few days) that also has an
# official Linux build (the fallback on Linux other than Debian/Ubuntu).
latest() {
  case $1 in
    ps5PayloadDev)
      gh api repos/ps5-payload-dev/pacbrew-repo/releases/latest \
        --jq 'select(any(.assets[]; .name == "ps5-payload-dev.tar.gz")) | .tag_name'
      ;;
    llvmVersion)
      local version
      version=$(curl -fsSL https://formulae.brew.sh/api/formula/llvm.json \
        | grep -o '"versions":{"stable":"[^"]*"' | sed 's/.*"stable":"//; s/"$//')
      [ -n "$version" ] || return 0
      gh api "repos/llvm/llvm-project/releases/tags/llvmorg-$version" \
        --jq "select(any(.assets[]; .name == \"LLVM-$version-Linux-X64.tar.xz\")) | \"$version\""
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
