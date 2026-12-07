#!/usr/bin/env bash
# ps5-payload-dev-toolchain: one shared, version-keyed install of the PS5
# payload SDK and the LLVM it needs, for every PS5 payload project on a machine.
# https://github.com/igorwojda/ps5-payload-dev-toolchain
#
# Projects run it through their ps5toolchainw wrapper. On its own:
#
#   toolchain.sh <command> --sdk-version <v> --llvm-version <x.y.z> [--home <dir>]
#
# Commands:
#   makefile  installs what is missing, then prints the path of a Makefile
#             fragment that sets everything a build needs. In a Makefile:
#               include $(shell ./ps5toolchainw makefile)
#   env       installs what is missing, then prints `export` lines for a shell
#             or CI step:  eval "$(./ps5toolchainw env)"
#   install   downloads and unpacks what is missing; does nothing when the
#             versions are already there.
#   resolve   prints where the toolchain is (or will be after install), without
#             downloading anything, as KEY=VALUE lines:
#               PS5_PAYLOAD_SDK=<the SDK; its bin/ holds prospero-clang>
#               LLVM_CONFIG=<llvm-config of the LLVM the SDK's wrappers run>
#               LLVM_LIB_DIR=<add to LD_LIBRARY_PATH; empty when not needed>
# Progress and errors go to stderr, so stdout only ever holds the answer.
#
# Cache root: --home, else $PS5_PAYLOAD_SDK_HOME, else ~/.ps5-payload-sdk.
#   <home>/sdk/<sdk-version>/   the SDK release, unpacked
#   <home>/llvm/<major>/        Debian/Ubuntu: LLVM from apt.llvm.org, unpacked
#   <home>/llvm/<x.y.z>/        other Linux: the official LLVM release, unpacked
#   <home>/make/                the Makefile fragments `makefile` writes
#
# Where LLVM comes from:
#   macOS          Homebrew's llvm@<major> and lld (shared with everything else
#                  on the Mac). Homebrew must be installed: https://brew.sh
#   Debian/Ubuntu  the apt.llvm.org packages for this release (and for the
#                  Ubuntu release a derivative such as Mint or Pop!_OS is based
#                  on), unpacked without sudo. About 150 MB.
#   other Linux    the official build from github.com/llvm/llvm-project
#                  releases (x86_64 and arm64). About 2 GB, so it is the
#                  fallback, also when apt.llvm.org has no packages for this
#                  release.
# Every download is checked against its SHA-256 checksum.
#
# LLVM version: Homebrew and apt.llvm.org only offer the latest release of a
# major version, so there LLVM is installed by its major version and then
# checked against the full version pinned: another major version is an error,
# another patch release (23.1.7 for a 23.1.6 pin) only a warning. A bare major
# version (23) skips the check.
set -euo pipefail

usage() {
  cat >&2 << 'EOF'
usage: toolchain.sh <command> --sdk-version <v> --llvm-version <x.y.z> [--home <dir>]

  makefile   install if needed, print the path of a Makefile fragment to include
  env        install if needed, print export lines:  eval "$(./ps5toolchainw env)"
  install    download the SDK and LLVM unless they are already there
  resolve    print PS5_PAYLOAD_SDK=, LLVM_CONFIG=, LLVM_LIB_DIR= (downloads nothing)
EOF
  exit 2
}

log() { echo "$@" >&2; }
die() {
  log "ps5-payload-dev-toolchain: error: $*"
  exit 1
}
need() { command -v "$1" > /dev/null 2>&1 || die "$1 is not installed. $2"; }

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
    *) log "toolchain.sh: unknown argument: $1"; usage ;;
  esac
done
case $cmd in makefile | env | install | resolve) ;; *) usage ;; esac
if [ -z "$sdk_version" ] || [ -z "$llvm_version" ] || [ -z "$home" ]; then usage; fi

os=$(uname -s)
case $os in
  Darwin | Linux) ;;
  *) die "$os is not supported. Use macOS or Linux; on Windows, run it inside WSL (https://learn.microsoft.com/windows/wsl/install)." ;;
esac

sdk_dir=$home/sdk/$sdk_version
sdk_path=$sdk_dir/opt/ps5-payload-sdk
sdk_url=https://github.com/ps5-payload-dev/pacbrew-repo/releases/download/$sdk_version/ps5-payload-dev.tar.gz
llvm_major=${llvm_version%%.*}
case $llvm_major in '' | *[!0-9]*) die "--llvm-version must look like 23.1.6 or 23, not $llvm_version" ;; esac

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

# sha256_check <sha256> <file>: GNU sha256sum, macOS's sha256sum or shasum.
sha256_check() {
  local actual
  actual=$({ sha256sum "$2" 2> /dev/null || shasum -a 256 "$2"; } | awk '{ print $1 }')
  [ "$actual" = "$1" ]
}

# --- Where LLVM is, installed or not ----------------------------------------

brew=
llvm_lib_dir=
# What the build adds to PATH (macOS: Homebrew's bin, where the SDK finds brew
# and ld.lld, also when make runs from an IDE whose PATH lacks it).
extra_path=
if [ "$os" = Darwin ]; then
  # brew may be missing from PATH (an IDE, a fresh shell); look where its
  # installer puts it: /opt/homebrew on Apple silicon, /usr/local on Intel.
  brew=$(command -v brew 2> /dev/null) || brew=
  for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [ -z "$brew" ] && [ -x "$b" ]; then brew=$b; fi
  done
  if [ -n "$brew" ]; then
    brew_prefix=$(cd "$(dirname "$brew")/.." && pwd)
    extra_path=$brew_prefix/bin
  elif [ "$(uname -m)" = arm64 ]; then
    brew_prefix=/opt/homebrew
  else
    brew_prefix=/usr/local
  fi
  # opt/llvm@<major> is a link Homebrew keeps for the formula and its alias.
  llvm_config=$brew_prefix/opt/llvm@$llvm_major/bin/llvm-config
else
  # Debian/Ubuntu (apt.llvm.org) or any other Linux (official release).
  deb_dir=$home/llvm/$llvm_major
  deb_config=$deb_dir/usr/lib/llvm-$llvm_major/bin/llvm-config
  release_dir=$home/llvm/$llvm_version
  release_config=$release_dir/bin/llvm-config
  # The Ubuntu release a derivative is based on, else the Debian/Ubuntu one.
  codename=
  if [ -r /etc/os-release ]; then
    # shellcheck source=/dev/null
    codename=$(. /etc/os-release && echo "${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}")
  fi
  if [ -x "$deb_config" ]; then
    llvm_config=$deb_config
  elif [ -x "$release_config" ]; then
    llvm_config=$release_config
  elif [ -n "$codename" ] && command -v dpkg-deb > /dev/null; then
    llvm_config=$deb_config
  else
    llvm_config=$release_config
  fi
  # apt.llvm.org's libLLVM and libclang-cpp sit in usr/lib/<arch>-linux-gnu,
  # where the loader only looks when told to. The official release finds its
  # libraries by itself.
  if [ "$llvm_config" = "$deb_config" ]; then
    for d in "$deb_dir"/usr/lib/*-linux-gnu; do
      if [ -d "$d" ]; then llvm_lib_dir=$d; break; fi
    done
  fi
fi

# --- Install -----------------------------------------------------------------

install_sdk() {
  if [ -x "$sdk_path/bin/prospero-clang" ]; then
    log "PS5 payload SDK $sdk_version: $sdk_dir"
    return
  fi
  need curl "Install curl with your package manager."
  log "Downloading PS5 payload SDK $sdk_version (about 220 MB)"
  new_tmp "$home/sdk"
  mkdir "$tmp/root"
  curl -fsSL --retry 3 "$sdk_url" | tar xz -C "$tmp/root" \
    || die "could not download $sdk_url. Check that ps5PayloadDev=$sdk_version is a release of https://github.com/ps5-payload-dev/pacbrew-repo/releases and that you are online."
  [ -x "$tmp/root/opt/ps5-payload-sdk/bin/prospero-clang" ] \
    || die "$sdk_url has no opt/ps5-payload-sdk/bin/prospero-clang"
  rm -rf "$sdk_dir"
  publish "$sdk_dir"
  log "PS5 payload SDK $sdk_version installed in $sdk_dir"
}

install_llvm_macos() {
  [ -n "$brew" ] || die "Homebrew is needed to install LLVM on macOS. Install it from https://brew.sh, then run this again."
  local formula missing=()
  for formula in "llvm@$llvm_major" lld; do
    "$brew" --prefix --installed "$formula" > /dev/null 2>&1 || missing+=("$formula")
  done
  if [ ${#missing[@]} -gt 0 ]; then
    log "Installing ${missing[*]} with Homebrew"
    "$brew" install "${missing[@]}" >&2
  fi
}

# What the SDK runs: clang, ld.lld, llvm-ar/nm/objcopy/ranlib/strip and
# llvm-config, plus the libraries and clang's built-in headers they need. The
# apt.llvm.org packages are unpacked, not installed: no sudo, no apt state.
# Returns 1, leaving nothing behind, when apt.llvm.org has no packages for this
# release, so the caller can fall back to the official release.
install_llvm_deb() {
  local v=$llvm_major arch base pkg file sha
  local packages="clang-$v lld-$v llvm-$v libllvm$v libclang-cpp$v libclang-common-$v-dev"
  arch=$(dpkg --print-architecture)
  base=https://apt.llvm.org/$codename
  new_tmp "$home/llvm"
  if ! curl -fsSL --retry 3 "$base/dists/llvm-toolchain-$codename-$v/main/binary-$arch/Packages.gz" -o "$tmp/Packages.gz"; then
    log "apt.llvm.org has no LLVM $v for $codename/$arch"
    cleanup
    tmp=
    return 1
  fi
  log "Downloading LLVM $v for $codename/$arch from apt.llvm.org (about 150 MB)"
  gunzip "$tmp/Packages.gz"
  mkdir "$tmp/root"
  for pkg in $packages; do
    file='' sha=''
    read -r file sha < <(awk -v p="$pkg" '
      /^Package: / { n = $2 }
      n == p && /^Filename: / { f = $2 }
      n == p && /^SHA256: / { s = $2 }
      END { if (f) print f, s }' "$tmp/Packages") || true
    [ -n "$file" ] || die "$pkg not found on apt.llvm.org for $codename"
    curl -fsSL --retry 3 "$base/$file" -o "$tmp/$pkg.deb"
    sha256_check "$sha" "$tmp/$pkg.deb" || die "checksum mismatch for $pkg"
    dpkg-deb -x "$tmp/$pkg.deb" "$tmp/root"
    log "  $pkg"
  done
  publish "$deb_dir"
  llvm_config=$deb_config
  for d in "$deb_dir"/usr/lib/*-linux-gnu; do
    if [ -d "$d" ]; then llvm_lib_dir=$d; break; fi
  done
  log "LLVM $v installed in $deb_dir"
}

# The official build from llvm-project's GitHub release, for any Linux. Its
# checksum comes from the GitHub API, which lists every asset's SHA-256.
install_llvm_release() {
  local arch asset url sha
  case $llvm_version in
    *.*.*) ;;
    *) die "this Linux needs the official LLVM release, so pin the full version (like 23.1.6) in llvmVersion, not $llvm_version" ;;
  esac
  case $(uname -m) in
    x86_64 | amd64) arch=X64 ;;
    aarch64 | arm64) arch=ARM64 ;;
    *) die "LLVM publishes no Linux build for $(uname -m)" ;;
  esac
  need xz "Install xz (xz-utils) with your package manager."
  asset=LLVM-$llvm_version-Linux-$arch.tar.xz
  url=https://github.com/llvm/llvm-project/releases/download/llvmorg-$llvm_version/$asset
  sha=$(curl -fsSL --retry 3 ${GITHUB_TOKEN:+-H "Authorization: Bearer $GITHUB_TOKEN"} "https://api.github.com/repos/llvm/llvm-project/releases/tags/llvmorg-$llvm_version" \
    | awk -v a="\"$asset\"" '
        $1 == "\"name\":" && index($2, a) == 1 { found = 1 }
        found && $1 == "\"digest\":" { gsub(/[",]|sha256:/, "", $2); print $2; found = 0 }') \
    || true
  [ -n "$sha" ] || die "LLVM $llvm_version has no $asset on https://github.com/llvm/llvm-project/releases (or GitHub's API is rate limited; try again in an hour)"
  log "Downloading LLVM $llvm_version for Linux $arch from github.com/llvm/llvm-project (about 2 GB)"
  new_tmp "$home/llvm"
  curl -fL --retry 3 --progress-bar "$url" -o "$tmp/$asset"
  sha256_check "$sha" "$tmp/$asset" || die "checksum mismatch for $asset"
  mkdir "$tmp/root"
  tar xJf "$tmp/$asset" -C "$tmp/root" --strip-components=1
  rm "$tmp/$asset"
  publish "$release_dir"
  llvm_config=$release_config
  llvm_lib_dir=
  log "LLVM $llvm_version installed in $release_dir"
}

install_llvm_linux() {
  if [ -x "$llvm_config" ]; then
    return
  fi
  need curl "Install curl with your package manager."
  if [ "$llvm_config" = "$deb_config" ] && install_llvm_deb; then
    return
  fi
  install_llvm_release
}

# The installed LLVM against the pinned version (see the top of this file).
check_llvm() {
  local installed missing
  if ! installed=$(LD_LIBRARY_PATH="$llvm_lib_dir${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" "$llvm_config" --version 2> /dev/null); then
    missing=
    if command -v ldd > /dev/null; then
      missing=$(LD_LIBRARY_PATH="$llvm_lib_dir" ldd "$llvm_config" 2> /dev/null | awk '/not found/ { printf " %s", $1 }')
    fi
    [ -z "$missing" ] || die "LLVM at $llvm_config can't start: these system libraries are missing:$missing. Install them with your package manager, then run this again."
    die "LLVM at $llvm_config does not run. Remove ${llvm_config%/bin/llvm-config} and run this again."
  fi
  installed=${installed%%[!0-9.]*}
  if [ "${installed%%.*}" != "$llvm_major" ]; then
    die "LLVM $installed at $llvm_config, but $llvm_version is pinned"
  fi
  if [ "$llvm_version" != "$llvm_major" ] && [ "$installed" != "$llvm_version" ]; then
    log "warning: LLVM $installed installed, $llvm_version pinned. Homebrew and apt.llvm.org only offer the latest $llvm_major.x; update llvmVersion to $installed once builds work with it."
  else
    log "LLVM $installed: ${llvm_config%/bin/llvm-config}"
  fi
}

install() {
  install_sdk
  if [ "$os" = Darwin ]; then install_llvm_macos; else install_llvm_linux; fi
  check_llvm
}

# Installs only when something is missing, so a build that is already set up
# pays for a few file checks, not a Homebrew or network call.
ensure_installed() {
  if [ ! -x "$sdk_path/bin/prospero-clang" ] || [ ! -x "$llvm_config" ] \
    || { [ "$os" = Darwin ] && [ ! -x "$brew_prefix/bin/ld.lld" ]; }; then
    install
  fi
}

# --- Commands ------------------------------------------------------------------

case $cmd in
  install)
    install
    ;;

  resolve)
    echo "PS5_PAYLOAD_SDK=$sdk_path"
    echo "LLVM_CONFIG=$llvm_config"
    echo "LLVM_LIB_DIR=$llvm_lib_dir"
    ;;

  env)
    ensure_installed
    printf 'export PS5_PAYLOAD_SDK=%q\n' "$sdk_path"
    printf 'export LLVM_CONFIG=%q\n' "$llvm_config"
    # shellcheck disable=SC2016 # expanded by the shell that evals this
    [ -z "$extra_path" ] || printf 'export PATH=%q:"$PATH"\n' "$extra_path"
    # shellcheck disable=SC2016
    [ -z "$llvm_lib_dir" ] || printf 'export LD_LIBRARY_PATH=%q"${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"\n' "$llvm_lib_dir"
    ;;

  makefile)
    ensure_installed
    case $sdk_path$llvm_config in
      *[[:space:]]*) die "the cache path has a space in it, which make can't handle. Set PS5_PAYLOAD_SDK_HOME to a path without spaces." ;;
    esac
    mkdir -p "$home/make"
    fragment=$home/make/sdk-$sdk_version-llvm-$llvm_version.mk
    new=$(mktemp "$home/make/.mk.XXXXXX")
    {
      echo "# Written by ps5-payload-dev-toolchain on every build; edits are lost."
      echo "# A PS5_PAYLOAD_SDK or LLVM_CONFIG set in the environment wins (?=)."
      echo "PS5_PAYLOAD_SDK ?= $sdk_path"
      echo "LLVM_CONFIG ?= $llvm_config"
      echo "# The SDK's prospero-* tools find clang and lld through LLVM_CONFIG."
      echo "export PS5_PAYLOAD_SDK LLVM_CONFIG"
      if [ -n "$extra_path" ]; then
        echo "# Homebrew's bin, where the SDK finds ld.lld."
        echo "export PATH := $extra_path:\$(PATH)"
      fi
      if [ -n "$llvm_lib_dir" ]; then
        echo "# libLLVM and libclang-cpp, where the loader only looks when told to."
        echo "export LD_LIBRARY_PATH := $llvm_lib_dir\$(if \$(LD_LIBRARY_PATH),:\$(LD_LIBRARY_PATH))"
      fi
    } > "$new"
    if cmp -s "$new" "$fragment"; then rm "$new"; else mv "$new" "$fragment"; fi
    echo "$fragment"
    ;;
esac
