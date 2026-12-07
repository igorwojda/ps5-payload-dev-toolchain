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

## Requirements

| Machine | What it needs | Where LLVM comes from |
| :--- | :--- | :--- |
| macOS (Apple silicon or Intel) | [Homebrew](https://brew.sh) | Homebrew (`llvm@<major>` and `lld`) |
| Ubuntu, Debian and derivatives (Mint, Pop!_OS, WSL) | `curl` | apt.llvm.org packages, unpacked without `sudo` (about 150 MB) |
| Any other Linux, x86_64 or arm64 (Fedora, Arch, ...) | `curl`, `xz` | The official [LLVM release](https://github.com/llvm/llvm-project/releases) (about 2 GB) |
| Windows | [WSL](https://learn.microsoft.com/windows/wsl/install) with Ubuntu | As Ubuntu |

Plus `bash`, `make`, `tar` and `gzip`, which nearly every system has. Nothing
else to install and no environment variables to set: the wrapper downloads the
SDK and LLVM the first time you build.

## Add it to a project

1. In your project's root, next to the Makefile, download the wrapper and the
   file that pins the versions:

   ```bash
   curl -fsSLO https://github.com/igorwojda/ps5-payload-dev-toolchain/releases/latest/download/ps5toolchainw
   curl -fsSLO https://github.com/igorwojda/ps5-payload-dev-toolchain/releases/latest/download/ps5-payload-dev-toolchain.properties
   chmod +x ps5toolchainw
   ```

   `ps5-payload-dev-toolchain.properties` looks like this; change a version to
   upgrade (see [Upgrade the SDK or LLVM](#upgrade-the-sdk-or-llvm)):

   ```properties
   # ps5-payload-dev-toolchain itself https://github.com/igorwojda/ps5-payload-dev-toolchain
   toolchainVersion=1.1.0

   # ps5PayloadDev https://github.com/ps5-payload-dev/pacbrew-repo
   ps5PayloadDev=v0.41.1

   # llvmVersion https://github.com/llvm/llvm-project
   llvmVersion=23.1.7
   ```

2. Add one line at the top of your Makefile:

   ```make
   # PS5 payload SDK and LLVM (https://github.com/igorwojda/ps5-payload-dev-toolchain):
   # sets PS5_PAYLOAD_SDK and what the SDK needs; downloads them the first time.
   include $(shell ./ps5toolchainw makefile)

   hello.elf: hello.c
   	$(PS5_PAYLOAD_SDK)/bin/prospero-clang -o $@ $<
   ```

3. Commit `ps5toolchainw` and `ps5-payload-dev-toolchain.properties`, then
   run `make`. The first build downloads the SDK and LLVM; every build after
   that starts right away.

The SDK's tools are in `$(PS5_PAYLOAD_SDK)/bin/`: `prospero-clang`,
`prospero-clang++`, `prospero-cmake`, `prospero-strip` and the rest. A
`PS5_PAYLOAD_SDK` or `LLVM_CONFIG` already set in the environment wins.

### Without make

In a shell script or a CI step:

```bash
eval "$(./ps5toolchainw env)"
"$PS5_PAYLOAD_SDK/bin/prospero-clang" -o hello.elf hello.c
```

## Commands

| Command | What it does |
| :--- | :--- |
| `./ps5toolchainw makefile` | Installs what is missing, then prints the path of a Makefile fragment that sets `PS5_PAYLOAD_SDK`, `LLVM_CONFIG`, `PATH` and `LD_LIBRARY_PATH`. For `include $(shell ...)`. |
| `./ps5toolchainw env` | Installs what is missing, then prints the same as `export` lines, for `eval "$(...)"`. |
| `./ps5toolchainw install` | Downloads the pinned SDK and LLVM unless they are already there. |
| `./ps5toolchainw resolve` | Prints `PS5_PAYLOAD_SDK=`, `LLVM_CONFIG=` and `LLVM_LIB_DIR=` lines. Downloads nothing. |
| `./ps5toolchainw help` | Shows these commands. |

Progress and errors go to stderr. The first time you run the wrapper on a
machine, it downloads the pinned release of `toolchain.sh` from this repo and
checks it against the SHA-256 GitHub lists for that release before running it.

## Troubleshooting

| Message | Fix |
| :--- | :--- |
| `could not download .../releases/download/vX.Y.Z/...` | `toolchainVersion` names a release that doesn't exist. Pick one from [Releases](https://github.com/igorwojda/ps5-payload-dev-toolchain/releases). |
| `Homebrew is needed to install LLVM on macOS` | Install [Homebrew](https://brew.sh), then build again. |
| `these system libraries are missing: ...` | Install the listed libraries with your package manager. |
| `warning: LLVM 23.1.8 installed, 23.1.7 pinned` | Harmless. Update `llvmVersion` once your builds work with it. |
| `Unable to find brew` or `linker command failed` on macOS | Your Makefile reads the paths with `resolve`. Switch to the `include` line above, which puts Homebrew on `PATH` for the build. |

## Where it installs

```
~/.ps5-payload-sdk/                  # set PS5_PAYLOAD_SDK_HOME to move it
├── sdk/v0.41.1/opt/ps5-payload-sdk/ # the SDK, one folder per version
├── llvm/23/                         # Debian/Ubuntu: LLVM from apt.llvm.org
├── llvm/23.1.7/                     # other Linux: the official LLVM release
├── make/                            # the fragments `makefile` writes
└── wrapper/1.1.0/toolchain.sh       # the toolchain script, one folder per release
```

macOS uses Homebrew's LLVM, which every project shares already. Every download
is checked against its SHA-256 checksum.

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
`make`. The old SDK stays in the cache for any project that still
pins it.

## GitHub Actions

[gha-ps5-payload-dev-toolchain](https://github.com/igorwojda/gha-ps5-payload-dev-toolchain)
sets the toolchain up in one step: it runs your `ps5toolchainw`, caches the SDK
and LLVM keyed by the properties file, and sets `PS5_PAYLOAD_SDK` for the rest
of the job. Works on Linux and macOS runners.

```yaml
- uses: actions/checkout@v7
- uses: igorwojda/gha-ps5-payload-dev-toolchain@v1
- run: make
```

## Use it without the wrapper

`toolchain.sh` also runs on its own:

```bash
toolchain.sh {makefile|env|install|resolve} --sdk-version v0.41.1 --llvm-version 23.1.7 [--home <dir>]
```

To try a local change to it from a project, set
`PS5_PAYLOAD_DEV_TOOLCHAIN_SCRIPT=/path/to/toolchain.sh`, and the wrapper runs that
file instead of the release.

## Releasing

Run the **Release** workflow from the Actions tab, or:

```bash
gh workflow run release.yml -f bump=patch
```

It runs the checks, then publishes `vX.Y.Z` with the toolchain script and a
`ps5toolchainw` and `ps5-payload-dev-toolchain.properties` pinned
to that release. Then it downloads the wrapper from the release and runs it,
the same way a project would. Last, it opens a pull request that pins the new
release as `toolchainVersion`.

## Keeping the versions current

The versions in `ps5-payload-dev-toolchain.properties` and its copy in this
README must match; the **Check versions in sync** check fails otherwise. Change
both with `scripts/versions.sh set <key> <value>`.

The **Update versions** workflow runs every day at 06:00 Poland time. When a
newer [SDK release](https://github.com/ps5-payload-dev/pacbrew-repo/releases) or
[LLVM release](https://github.com/llvm/llvm-project/releases) is out (one
Homebrew offers and with an official Linux build, so every machine can install
it), it opens a pull request that changes both places and merges once the
checks pass.

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
