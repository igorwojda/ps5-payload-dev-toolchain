# ps5-payload-toolchain

One shared install of the [PS5 payload SDK](https://github.com/ps5-payload-dev/pacbrew-repo)
and the LLVM it needs, for every PS5 payload project on your machine. It works
like the Gradle wrapper: a project commits a small script and a file with the
versions it needs, and the script downloads anything that is missing.

## The problem it solves

A PS5 payload needs the payload SDK (about 700 MB) and a matching LLVM. When
every project downloads its own copy into its folder:

- **It wastes disk space and time.** Each clone and each git worktree gets
  another 700 MB, and every new one downloads it again.
- **The setup code is copied around.** Every project carries the same download
  and version-check logic in its Makefile.

With ps5-payload-toolchain, each SDK and LLVM version is downloaded **once per
machine**, into `~/.ps5-payload-sdk`. Every project that pins the same version
uses that copy, and projects that pin different versions can sit side by side.

## Add it to a project

1. Download the wrapper and its properties file into your project's root, next
   to the Makefile:

   ```sh
   curl -fsSLO https://github.com/igorwojda/ps5-payload-toolchain/releases/latest/download/ps5toolchainw
   curl -fsSLO https://github.com/igorwojda/ps5-payload-toolchain/releases/latest/download/ps5-payload-toolchain.properties
   chmod +x ps5toolchainw
   ```

2. Pin the versions in `ps5-payload-toolchain.properties`:

   ```properties
   # ps5 Toolchain
   toolchainVersion=1.0.0

   # Dependencies
   sdkVersion=v0.41.1
   llvmVersion=23
   ```

   `toolchainVersion` is a release of this repo, `sdkVersion` a release of
   [ps5-payload-dev/pacbrew-repo](https://github.com/ps5-payload-dev/pacbrew-repo/releases),
   and `llvmVersion` the LLVM major version.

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

   ```sh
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
└── wrapper/1.0.0/toolchain.sh       # the toolchain script, one folder per release
```

- **macOS:** LLVM comes from Homebrew (`llvm@<version>` and `lld`), which is
  already shared by every project.
- **Ubuntu/Debian:** the apt.llvm.org packages are unpacked into the cache
  without `sudo`, and their checksums are verified.

Removing a version you no longer need is just `rm -rf ~/.ps5-payload-sdk/sdk/<version>`.

## Upgrade the SDK or LLVM

Change `sdkVersion` or `llvmVersion` in the properties file and run
`make toolchain`. The old version stays in the cache for any project that still
pins it.

## Cache it in CI

Cache the folder, keyed by the properties file:

```yaml
- uses: actions/cache@v6
  with:
    path: ~/.ps5-payload-sdk
    key: ps5-payload-toolchain-${{ runner.os }}-${{ runner.arch }}-${{ hashFiles('ps5-payload-toolchain.properties') }}
- run: make toolchain
```

## Use it without the wrapper

`toolchain.sh` also runs on its own:

```sh
toolchain.sh {install|resolve} --sdk-version v0.41.1 --llvm-version 23 [--home <dir>]
```

To try a local change to it from a project, set
`PS5_PAYLOAD_TOOLCHAIN_SCRIPT=/path/to/toolchain.sh`, and the wrapper runs that
file instead of the release.

## Releasing

Run the **Release** workflow from the Actions tab, or:

```sh
gh workflow run release.yml -f bump=patch
```

It runs the checks, then publishes `vX.Y.Z` with the toolchain script, its
checksum, and a `ps5toolchainw` and `ps5-payload-toolchain.properties` pinned
to that release. Last, it downloads the wrapper from the release and runs it,
the same way a project would.

## License

MIT
