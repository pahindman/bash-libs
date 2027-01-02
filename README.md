# bash-libs

[![CI](https://github.com/pahindman/bash-libs/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/pahindman/bash-libs/actions/workflows/ci.yml)
[![pre-commit.ci status](https://results.pre-commit.ci/badge/github/pahindman/bash-libs/main.svg)](https://results.pre-commit.ci/latest/github/pahindman/bash-libs/main)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

A small collection of Bash utility scripts for terminal status indicators and argument
parsing. The scripts are designed to be sourced from other Bash scripts rather than
executed directly. The scripts also use the `BASH_LIB_DIR` environment variable to locate
the library files, so they can be installed in a non-standard location and still be
sourced by other scripts.  The `Makefile` included in this repository will install the
scripts into the `BASH_LIB_DIR`, and if none is defined then it will install them into
`$HOME/.local/share/bash-libs` and suggest pointing `BASH_LIB_DIR` there.

## Included libs

### `getopt.bash`

Wraps the system `getopt` command so a script can source the helper, pass its short and
long option specs, and then iterate over a canonicalized argument list.

Typical pattern:

```bash
source getopt.bash "ho:" "help,opt:" "$0" "$@"

while true; do
  opt=$1
  shift
  case "$opt" in
    -h|--help)
      echo "Usage: $0 [-h|--help] [-o|--opt]"
      exit 0
      ;;
    -o|--opt)
      option_value=$1
      shift
      ;;
    --)
      break
      ;;
    *)
      echo "Error: getopt was configured incorrectly." >&2
      exit 3
      ;;
  esac
done
```

### `package_manager.bash`

Manages per-user software installations without `sudo` (defaulting to `~/.local`) using
simple Bash manifest files. Multiple versions of a package can be installed
simultaneously, with one version active at a time via GNU `stow` by default.

Public API:

- `package_manager::install <manifest>`
- `package_manager::activate <name> <version>`
- `package_manager::switch <name> <version>`
- `package_manager::deactivate <name> <version>`
- `package_manager::uninstall <name> <version>`

Configuration environment variables:

- `PREFIX` — install prefix for active links (default: `$HOME/.local`)
- `PACKAGES_DIR` — persistent storage for installed versions (default:
  `${XDG_DATA_HOME:-$HOME/.local/share}/pkg-runner`)
- `STATE_DIR` — tracks the active version per package (default:
  `${XDG_STATE_HOME:-$HOME/.local/state}/pkg-runner`)
- `DRY_RUN` — set to `1` to print planned steps without making changes (default: `0`)

Minimal manifest example for a prebuilt tarball:

```bash
PKG_NAME="tool"
PKG_VERSION="1.0.0"
PKG_URL="https://example.com/tool-1.0.0-linux-amd64.tar.gz"
PKG_CHECKSUM="<sha256sum>"
```

Manifests can optionally override lifecycle hooks (`pkg_download_hook`,
`pkg_verify_hook`, `pkg_extract_hook`, `pkg_build_hook`, `pkg_install_hook`,
`pkg_activate_hook`, `pkg_deactivate_hook`, `pkg_uninstall_hook`).

> **Note on tarball layout:** The default `pkg_extract_hook` runs
> `tar -xf "$archive" -C "$dest" --strip-components=1`, so it expects archives wrapped in
> a single top-level directory (e.g. `tool-1.0.0/bin/tool`). For tarballs whose files sit
> directly at the archive root (e.g. `bin/tool` or flat binaries), override
> `pkg_extract_hook` in the manifest to omit `--strip-components=1`.

### `progress_bar.bash`

Provides a simple progress bar in the terminal margin. Use the public API:

- `progress_bar::start`
- `progress_bar::update -c "caption" -n <value> -t <total>`
- `progress_bar::stop`

The script installs SIGWINCH and EXIT handlers that preserve any existing traps already
set by the parent script, as implemented in `trap.bash`.

### `spinner.bash`

Provides spinner helpers for terminal status messages. Supported entry points include:

- `automatic_spinner::start_at_cursor "message" [sleep_time]`
- `automatic_spinner::start_in_margin "message" [sleep_time]`
- `manual_spinner::start_at_cursor "message"`
- `manual_spinner::start_in_margin "message"`
- `spinner::stop "done message"`

The spinner redraws itself cleanly and restores terminal state when stopped.

### `terminal.bash`

Low-level terminal helpers for saving/restoring cursor position, moving the cursor,
erasing lines, and setting a scroll region. This is the building block used by the spinner
and progress bar helpers.

### `trap.bash`

Manages chained signal traps so multiple scripts or modules can append and remove handlers
without clobbering each other.

## Installing the libs

The repository includes a `Makefile` that links each top-level `*.bash` helper into
`$BASH_LIB_DIR` (or `$HOME/.local/share/bash-libs` by default):

```bash
make install
```

The install location is controlled by the `PREFIX` variable:

```bash
PREFIX=/usr/local make install
```

To remove the symlinks created by the repo:

```bash
make uninstall
```

## Testing

The repository’s test suite is in `test/` and uses Bats.

Before running tests, initialize the pinned Git submodules from `.gitmodules`:

```bash
git submodule update --init --recursive
```

Then install Bats and run the suite:

```bash
bats test --print-output-on-failure
```

The GitHub Actions workflow in `.github/workflows/ci.yml` does the same setup with
`actions/checkout` using `submodules: recursive` and `bats-core/bats-action` before
invoking:

```bash
bats test --print-output-on-failure
```

## Repository structure

- `*.bash` — sourceable Bash helper libraries
- `test/*.bats` — Bats coverage for the helper APIs
- `Makefile` — install/uninstall libs into $BASH_LIB_DIR
- `.github/workflows/ci.yml` — CI test workflow
