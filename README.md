# ps5-payload-dev-toolchain

One shared install of the [PS5 payload SDK](https://github.com/ps5-payload-dev/pacbrew-repo)
and the [LLVM](https://github.com/llvm/llvm-project) it needs, for every PS5
payload project on your machine. It works like the Gradle wrapper: a project
commits a small script and a file with the versions it needs, and the script
downloads anything that is missing.

## The problem it solves

A PS5 payload needs the payload SDK (a 217 MB download, about 700 MB on disk
once unpacked) and a matching LLVM. When every project downloads its own copy
into its folder:

- **It wastes disk space and time.** Each clone and each git worktree gets
  another 700 MB on disk, and every new one downloads it again.
- **The setup code is copied around.** Every project carries the same download
  and version-check logic in its Makefile.

With ps5-payload-dev-toolchain, each SDK and LLVM version is downloaded **once per
machine**, into `~/.ps5-payload-sdk`. Every project that pins the same version
uses that copy, and projects that pin different versions can sit side by side.

## Add it to a project

1. Download the wrapper and its properties file into your project's root, next
   to the Makefile:

   ```bash
   curl -fsSLO https://github.com/igorwojda/ps5-payload-dev-toolchain/releases/latest/download/ps5toolchainw
   curl -fsSLO https://github.com/igorwojda/ps5-payload-dev-toolchain/releases/latest/download/ps5-payload-dev-toolchain.properties
   chmod +x ps5toolchainw
   ```

2. Pin the versions in `ps5-payload-dev-toolchain.properties`:

   ```properties
   # ps5-payload-dev-toolchain itself https://github.com/igorwojda/ps5-payload-dev-toolchain
   toolchainVersion=2.0.0

   # ps5PayloadDev https://github.com/ps5-payload-dev/pacbrew-repo
   ps5PayloadDev=v0.41.1

   # llvmVersion https://github.com/llvm/llvm-project
   llvmVersion=23.1.6
   ```

   - `toolchainVersion`: a release of this repo.
   - `ps5PayloadDev`: a release of the SDK,
     [ps5-payload-dev/pacbrew-repo](https://github.com/ps5-payload-dev/pacbrew-repo/releases).
   - `llvmVersion`: the full LLVM version your builds are tested with (see
     [LLVM version](#llvm-version)).

3. Read the paths in your Makefile, and add a `toolchain` target that installs
   the SDK and LLVM:

   ```make
   # PS5_PAYLOAD_SDK, LLVM_CONFIG and LLVM_LIB_DIR from ps5toolchainw. ?= keeps
   # values set in the environment.
   TOOLCHAIN := $(shell ./ps5toolchainw resolve)
   toolchain_key = $(firstword $(subst =, ,$(1)))
   $(foreach kv,$(TOOLCHAIN),$(eval $(call toolchain_key,$(kv)) ?= $(patsubst $(call toolchain_key,$(kv))=%,%,$(kv))))
   export LLVM_CONFIG
   ifneq ($(LLVM_LIB_DIR),)
     export LD_LIBRARY_PATH := $(LLVM_LIB_DIR)$(if $(LD_LIBRARY_PATH),:$(LD_LIBRARY_PATH))
   endif

   toolchain:
   	./ps5toolchainw install
   ```

4. Commit both files, then build:

   ```bash
   make toolchain   # downloads the first time, does nothing after that
   make
   ```

The compilers are in `$(PS5_PAYLOAD_SDK)/bin/` (`prospero-clang`,
`prospero-clang++`, `prospero-cmake` and the rest).

## Commands

| Command | What it does |
| :--- | :--- |
| `./ps5toolchainw install` | Downloads the pinned SDK and LLVM unless they are already there. Progress goes to stderr. |
| `./ps5toolchainw resolve` | Prints `PS5_PAYLOAD_SDK=`, `LLVM_CONFIG=` and `LLVM_LIB_DIR=` lines. Downloads nothing, so it is fast enough to run on every `make`. |

The first time you run the wrapper on a machine, it downloads the pinned
release of `toolchain.sh` from this repo and checks its SHA-256 before running
it.

## Where it installs

```
~/.ps5-payload-sdk/                  # set PS5_PAYLOAD_SDK_HOME to move it
├── sdk/v0.41.1/opt/ps5-payload-sdk/ # the SDK, one folder per version
├── llvm/23/                         # Linux: LLVM from apt.llvm.org, unpacked
└── wrapper/2.0.0/toolchain.sh       # the toolchain script, one folder per release
```

- **macOS:** LLVM comes from Homebrew (`llvm@<major>` and `lld`), which is
  already shared by every project.
- **Ubuntu/Debian:** the apt.llvm.org packages are unpacked into the cache
  without `sudo`, and their checksums are verified.

Removing a version you no longer need is just `rm -rf ~/.ps5-payload-sdk/sdk/<version>`.

## LLVM version

Homebrew and apt.llvm.org only offer the latest release of each LLVM major
version, so `install` installs LLVM by its major version (23) and then checks
the full version you pinned:

| Installed | Pinned `23.1.6` |
| :--- | :--- |
| `23.1.6` | OK |
| `23.1.7` | Warning; the build goes on. Update `llvmVersion` once your builds work with it. |
| `24.1.0` | Error |

Pin a version Homebrew and apt.llvm.org offer now. A release that only exists on
[llvm-project](https://github.com/llvm/llvm-project/releases) can't be installed
on macOS until Homebrew has it.

## Upgrade the SDK or LLVM

Change `ps5PayloadDev` or `llvmVersion` in the properties file and run
`make toolchain`. The old SDK stays in the cache for any project that still
pins it.

## Cache it in CI

Cache the folder, keyed by the properties file:

```yaml
- uses: actions/cache@v6
  with:
    path: ~/.ps5-payload-sdk
    key: ps5-payload-dev-toolchain-${{ runner.os }}-${{ runner.arch }}-${{ hashFiles('ps5-payload-dev-toolchain.properties') }}
- run: make toolchain
```

## Use it without the wrapper

`toolchain.sh` also runs on its own:

```bash
toolchain.sh {install|resolve} --sdk-version v0.41.1 --llvm-version 23.1.6 [--home <dir>]
```

To try a local change to it from a project, set
`PS5_PAYLOAD_DEV_TOOLCHAIN_SCRIPT=/path/to/toolchain.sh`, and the wrapper runs that
file instead of the release.

## Releasing

Run the **Release** workflow from the Actions tab, or:

```bash
gh workflow run release.yml -f bump=patch
```

It runs the checks, then publishes `vX.Y.Z` with the toolchain script, its
checksum, and a `ps5toolchainw` and `ps5-payload-dev-toolchain.properties` pinned
to that release. Then it downloads the wrapper from the release and runs it,
the same way a project would. Last, it opens a pull request that pins the new
release as `toolchainVersion`.

## Keeping the versions current

The versions in `ps5-payload-dev-toolchain.properties` and its copy in this
README must match; the **Check versions in sync** check fails otherwise. Change
both with `scripts/versions.sh set <key> <value>`.

The **Update versions** workflow runs every day at 06:00 Poland time. When a
newer [SDK release](https://github.com/ps5-payload-dev/pacbrew-repo/releases) or
[LLVM release](https://github.com/llvm/llvm-project/releases) with a macOS build
is out, it opens a pull request that changes both places and merges once the
checks pass.

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
