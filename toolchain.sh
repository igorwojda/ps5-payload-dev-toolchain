#!/usr/bin/env bash
# ps5-payload-dev-toolchain: one shared, version-keyed install of the PS5
# payload SDK and the LLVM it needs, for every PS5 payload project on a machine.
# https://github.com/igorwojda/ps5-payload-dev-toolchain
#
#   toolchain.sh install --sdk-version <v> --llvm-version <x.y.z> [--home <dir>]
#   toolchain.sh resolve --sdk-version <v> --llvm-version <x.y.z> [--home <dir>]
#
# install  downloads and unpacks what is missing; does nothing when the
#          versions are already there. Progress goes to stderr.
# resolve  prints where the toolchain is (or will be after install), without
#          downloading anything, as KEY=VALUE lines on stdout:
#            PS5_PAYLOAD_SDK=<the SDK; its bin/ holds prospero-clang>
#            LLVM_CONFIG=<llvm-config of the LLVM the SDK's wrappers run>
#            LLVM_LIB_DIR=<add to LD_LIBRARY_PATH; Linux only, else empty>
#
# Cache root: --home, else $PS5_PAYLOAD_SDK_HOME, else ~/.ps5-payload-sdk.
#   <home>/sdk/<sdk-version>/        the SDK release, unpacked
#   <home>/llvm/<llvm-major>/        LLVM from apt.llvm.org, unpacked (Linux)
# macOS uses Homebrew's llvm@<major> instead, which is shared already.
#
# LLVM: Homebrew and apt.llvm.org only offer the latest release of a major
# version, so LLVM is installed by its major version and then checked against
# the full version pinned: another major version is an error, another patch
# release (23.1.7 for a 23.1.6 pin) only a warning. A bare major version (23)
# skips the check.
set -euo pipefail

usage() {
  echo "usage: toolchain.sh {install|resolve} --sdk-version <v> --llvm-version <x.y.z> [--home <dir>]" >&2
  exit 2
}

cmd=${1:-}
[ $# -gt 0 ] && shift
home=${PS5_PAYLOAD_SDK_HOME:-$HOME/.ps5-payload-sdk}
sdk_version=
llvm_version=
while [ $# -gt 0 ]; do
  case $1 in
    --sdk-version) sdk_version=${2:-}; shift 2 ;;
    --llvm-version) llvm_version=${2:-}; shift 2 ;;
    --home) home=${2:-}; shift 2 ;;
    -h | --help) usage ;;
    *) echo "toolchain.sh: unknown argument: $1" >&2; usage ;;
  esac
done
case $cmd in install | resolve) ;; *) usage ;; esac
if [ -z "$sdk_version" ] || [ -z "$llvm_version" ] || [ -z "$home" ]; then usage; fi

log() { echo "$@" >&2; }

sdk_dir=$home/sdk/$sdk_version
sdk_path=$sdk_dir/opt/ps5-payload-sdk
sdk_url=https://github.com/ps5-payload-dev/pacbrew-repo/releases/download/$sdk_version/ps5-payload-dev.tar.gz
llvm_major=${llvm_version%%.*}
case $llvm_major in '' | *[!0-9]*) echo "toolchain.sh: --llvm-version must look like 23.1.6 or 23, not $llvm_version" >&2; exit 2 ;; esac
llvm_dir=$home/llvm/$llvm_major

# Every download goes to a temporary directory next to its final place and is
# moved there whole, so a failed or interrupted download leaves nothing behind
# and two projects installing at once never see a half-unpacked tree.
tmp=
cleanup() { [ -z "$tmp" ] || rm -rf "$tmp"; }
trap cleanup EXIT
new_tmp() {
  mkdir -p "$1"
  tmp=$(mktemp -d "$1/.download.XXXXXX")
}
# Moves $tmp/root to $1, unless another process got there first.
publish() {
  if [ -e "$1" ]; then
    log "  already installed by another process"
  else
    mv "$tmp/root" "$1"
  fi
  cleanup
  tmp=
}

sha256_check() {
  if command -v sha256sum > /dev/null; then
    sha256sum --check --quiet
  else
    shasum -a 256 --check --quiet
  fi
}

install_sdk() {
  if [ -x "$sdk_path/bin/prospero-clang" ]; then
    log "PS5 payload SDK $sdk_version: $sdk_dir"
    return
  fi
  log "Downloading PS5 payload SDK $sdk_version"
  new_tmp "$home/sdk"
  mkdir "$tmp/root"
  curl -fsSL --retry 3 "$sdk_url" | tar xz -C "$tmp/root"
  [ -x "$tmp/root/opt/ps5-payload-sdk/bin/prospero-clang" ] \
    || { log "error: $sdk_url has no opt/ps5-payload-sdk/bin/prospero-clang"; exit 1; }
  rm -rf "$sdk_dir"
  publish "$sdk_dir"
  log "PS5 payload SDK $sdk_version installed in $sdk_dir"
}

install_llvm_macos() {
  if ! brew --prefix --installed "llvm@$llvm_major" > /dev/null 2>&1; then
    log "Installing LLVM $llvm_major with Homebrew"
    brew install "llvm@$llvm_major" lld >&2
  fi
}

# What the SDK runs: clang, ld.lld, llvm-ar/nm/objcopy/ranlib/strip and
# llvm-config, plus the libraries and clang's built-in headers they need. The
# apt.llvm.org packages are unpacked, not installed: no sudo, no apt state.
install_llvm_linux() {
  if [ -x "$llvm_dir/usr/lib/llvm-$llvm_major/bin/llvm-config" ]; then
    return
  fi
  local v=$llvm_major codename arch base pkg file sha
  local packages="clang-$v lld-$v llvm-$v libllvm$v libclang-cpp$v libclang-common-$v-dev"
  # shellcheck source=/dev/null
  codename=$(. /etc/os-release && echo "$VERSION_CODENAME")
  arch=$(dpkg --print-architecture)
  base=https://apt.llvm.org/$codename
  log "Downloading LLVM $v for $codename/$arch from apt.llvm.org"
  new_tmp "$home/llvm"
  curl -fsSL --retry 3 "$base/dists/llvm-toolchain-$codename-$v/main/binary-$arch/Packages.gz" | gunzip > "$tmp/Packages"
  mkdir "$tmp/root"
  for pkg in $packages; do
    file='' sha=''
    read -r file sha < <(awk -v p="$pkg" '
      /^Package: / { n = $2 }
      n == p && /^Filename: / { f = $2 }
      n == p && /^SHA256: / { s = $2 }
      END { if (f) print f, s }' "$tmp/Packages") || true
    [ -n "$file" ] || { log "error: $pkg not found on apt.llvm.org for $codename"; exit 1; }
    curl -fsSL --retry 3 "$base/$file" -o "$tmp/$pkg.deb"
    echo "$sha  $tmp/$pkg.deb" | sha256_check
    dpkg-deb -x "$tmp/$pkg.deb" "$tmp/root"
    log "  $pkg"
  done
  publish "$llvm_dir"
  log "LLVM $v installed in $llvm_dir"
}

# Where LLVM is, installed or not.
if [ "$(uname -s)" = Darwin ]; then
  llvm_config="$(brew --prefix "llvm@$llvm_major" 2> /dev/null || echo "/opt/homebrew/opt/llvm@$llvm_major")/bin/llvm-config"
  llvm_lib_dir=
else
  llvm_config=$llvm_dir/usr/lib/llvm-$llvm_major/bin/llvm-config
  # libLLVM and libclang-cpp sit in usr/lib/<arch>-linux-gnu, where the loader
  # only looks when told to.
  llvm_lib_dir=
  for d in "$llvm_dir"/usr/lib/*-linux-gnu; do
    if [ -d "$d" ]; then llvm_lib_dir=$d; break; fi
  done
fi

# The installed LLVM against the pinned version (see the top of this file).
check_llvm() {
  local installed
  installed=$(LD_LIBRARY_PATH="$llvm_lib_dir${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" "$llvm_config" --version)
  installed=${installed%%[!0-9.]*}
  if [ "${installed%%.*}" != "$llvm_major" ]; then
    log "error: LLVM $installed at $llvm_config, but $llvm_version is pinned"
    exit 1
  fi
  if [ "$llvm_version" != "$llvm_major" ] && [ "$installed" != "$llvm_version" ]; then
    log "warning: LLVM $installed installed, $llvm_version pinned. Homebrew and apt.llvm.org only offer the latest $llvm_major.x; update llvmVersion to $installed once builds work with it."
  else
    log "LLVM $installed: ${llvm_config%/bin/llvm-config}"
  fi
}

if [ "$cmd" = install ]; then
  install_sdk
  if [ "$(uname -s)" = Darwin ]; then install_llvm_macos; else install_llvm_linux; fi
  check_llvm
  exit 0
fi

# resolve
echo "PS5_PAYLOAD_SDK=$sdk_path"
echo "LLVM_CONFIG=$llvm_config"
echo "LLVM_LIB_DIR=$llvm_lib_dir"
