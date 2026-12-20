# shellcheck shell=bash

# --- Default hooks (can be overridden by a manifest) ---
pkg_download_hook() {
	# Download the package archive from the url to a temporary destination.
	local archive_url=$1
	local dest=$2

	curl -fsSL "$archive_url" -o "$dest"
}

pkg_verify_hook() {
	# Do what is necessary to verify that the package archive was downloaded without
	# errors. Typically this means calculating a checksum or hash and comparing to the
	# expected value that is provided as an argument.
	#
	# This default implementation uses SHA-256, or prompts for it if not provided.
	local archive=$1
	local sha=$2

	if [[ -z $sha && -t 0 ]]; then
		printf 'Expected SHA256 for %s: ' "$archive" >&2
		read -r sha
	fi

	[[ -n $sha ]] || {
		echo "error: PKG_CHECKSUM is empty" >&2
		return 1
	}

	printf '%s  %s\n' "$sha" "$archive" | sha256sum -c --status
}

pkg_extract_hook() {
	# Extract the archive to a temporary destination.  In general the archive may
	# include files that will not end up installed, but for archives that contain
	# prebuilt binaries the extracted, installed files may be identical.
	local archive=$1
	local dest=$2

	tar -xf "$archive" -C "$dest" --strip-components=1
}

pkg_build_hook() {
	# Build the software, if necessary.  This is a no-op for archives that contain
	# prebuilt binaries.

	# shellcheck disable=SC2034
	local build_dir=$1
}

pkg_install_hook() {
	# Copy the software to a persistent staging location.  Only the files to be
	# installed should be installed (e.g. no source code, or intermediate build
	# artifacts).  Multiple versions of a software package can be installed
	# simultaneously, each in its own directory, but only one of them can be
	# activated at a time.  To use the default activation method (GNU stow)
	# the installed folder must contain the directory hierarchy to be stowed.
	local build_dir=$1
	local package_dir=$2

	mkdir -p "$package_dir"
	cp -a "$build_dir/." "$package_dir/"
}

pkg_activate_hook() {
	# Make a particular package of installed software available from the PREFIX on the
	# system. By default GNU stow is used to link it into PREFIX.  If you override
	# pkg_activate_hook you should usually override pkg_deactivate_hook as well.
	#
	# The particular directory to be installed is received as an argument and should
	# be used rather than PKG_* variables, because this hook is also used in upgrade
	# and rollback scenarios.
	#
	# IMPORTANT: Custom implementations must be idempotent and symmetrical:
	# - Idempotent: calling activate twice should produce the same result as calling it once
	# - Symmetrical: pkg_deactivate_hook must be able to safely undo the effects of
	#   pkg_activate_hook, even if pkg_activate_hook failed partway through. This is
	#   necessary for proper rollback behavior during switch/upgrade operations.
	local package_dir=$1
	local target=$2

	mkdir -p "$target" && package_manager_internal::stow_cmd stow "$package_dir" "$target"
}

pkg_deactivate_hook() {
	# Reverse pkg_activate_hook for a package.  By default GNU stow is used to unlink
	# it from the install target.  If you override pkg_deactivate_hook you should
	# usually override pkg_activate_hook as well.
	#
	# The particular directory to be uninstalled is received as an argument and should
	# be used rather than PKG_* variables, because this hook is also used in upgrade
	# and rollback scenarios.
	#
	# IMPORTANT: Custom implementations must be idempotent and symmetrical:
	# - Idempotent: calling deactivate twice should produce the same result as calling it once
	# - Symmetrical: this hook must be able to safely undo any state changes made by
	#   pkg_activate_hook, even if pkg_activate_hook failed partway through. This is
	#   necessary for proper rollback behavior during switch/upgrade operations.
	local package_dir=$1
	local target=$2

	package_manager_internal::stow_cmd delete "$package_dir" "$target"
}

pkg_uninstall_hook() {
	# This hook provides an opportunity to do actions before a package directory is
	# automatically deleted.  By default it does nothing, but you could override it to
	# do things like remove user data or configuration files that were created by the
	# package.
	local package_dir=$1
}

# --- Execution helpers ---
package_manager_internal::stow_cmd() {
	local action=$1
	local package_dir=$2
	local target=$3

	local stow_dir pkg_entry
	stow_dir="$(dirname "$package_dir")"
	pkg_entry="$(basename "$package_dir")"

	local stow_flags=(--no-folding -v)
	local args=(-d "$stow_dir" -t "$target" "${stow_flags[@]}")

	case "$action" in
	stow) args+=(-S "$pkg_entry") ;;
	delete) args+=(-D "$pkg_entry") ;;
	*)
		echo "error: unknown stow action: $action" >&2
		return 1
		;;
	esac

	stow "${args[@]}"
}

: "${DRY_RUN:=0}"

: "${BASH_LIB_DIR:?BASH_LIB_DIR is required; set it to the directory containing the installed bash-libs *.bash files}"

# shellcheck source=/dev/null
source "${BASH_LIB_DIR}/trap.bash" || return 1

# --- Public API ---
package_manager::install() { package_manager_internal::run_package install "$@"; }
package_manager::activate() { package_manager_internal::run_package activate "$@"; }
package_manager::switch() { package_manager_internal::run_package switch "$@"; }
package_manager::deactivate() { package_manager_internal::run_package deactivate "$@"; }
package_manager::uninstall() { package_manager_internal::run_package uninstall "$@"; }

# --- Execution layer (sole owner of DRY_RUN) ---
package_manager_internal::run_step() {
	local desc="$1"
	shift
	if ((DRY_RUN)); then
		printf '[dry-run] %s\n' "$desc"
		return 0
	else
		printf '%s: ' "$desc"
		if "$@"; then
			printf 'done\n'
			return 0
		else
			local rc=$?
			printf 'ERROR(%s)\n' "$rc"
			return "$rc"
		fi
	fi
}

# --- Isolated per-package execution ---
# This function is executed in a subshell so that it can set variables and trap errors
# without affecting the caller.
package_manager_internal::run_package() (
	local action=$1
	shift

	case "$action" in
	install | activate | switch | deactivate | uninstall) ;;
	*)
		echo "error: unknown action: $action (expected install, activate, switch, deactivate, or uninstall)" >&2
		return 1
		;;
	esac

	: "${PREFIX:=$HOME/.local}"

	# Use XDG variables if set, otherwise default to $HOME/.local/{share,state}
	# This is where we store the built software packages, and record the
	# active version of each package.
	: "${STATE_DIR:=${XDG_STATE_HOME:-$HOME/.local/state}/pkg-runner}"
	: "${PACKAGES_DIR:=${XDG_DATA_HOME:-$HOME/.local/share}/pkg-runner}"

	validate_identifier() {
		local id=$1
		local context=$2

		# Reject empty identifiers
		if [[ -z $id ]]; then
			echo "error: $context is required" >&2
			return 1
		fi

		# Reject dot path components (. and ..) that refer to current/parent directory
		if [[ $id == "." ]] || [[ $id == ".." ]]; then
			echo "error: $context cannot be a dot path component: $id" >&2
			return 1
		fi

		# Reject identifiers containing path separators (prevents directory traversal)
		if [[ $id == */* ]] || [[ $id == *"\\"* ]]; then
			echo "error: $context cannot contain path separators: $id" >&2
			return 1
		fi

		# Reject identifiers starting with dash (prevents option injection in downstream tools)
		if [[ $id == -* ]]; then
			echo "error: $context cannot start with a dash: $id" >&2
			return 1
		fi

		return 0
	}

	local manifest=""
	if [[ $action == install ]]; then
		manifest=${1:-}
		if [[ -z $manifest ]]; then
			echo "error: manifest path is required" >&2
			return 1
		fi
		if ! [[ -r $manifest ]]; then
			echo "error: unreadable manifest: $manifest" >&2
			return 1
		fi

		# Reset variables that may be set by the manifest to their default values
		PKG_NAME=""
		PKG_VERSION=""
		PKG_URL=""
		PKG_CHECKSUM=""

		# shellcheck source=/dev/null
		if ! source "$manifest"; then
			echo "error: could not source $manifest" >&2
			return 1
		fi

		: "${PKG_NAME:?PKG_NAME is required}"
		: "${PKG_VERSION:?PKG_VERSION is required}"
		validate_identifier "$PKG_NAME" "PKG_NAME" || return 1
		validate_identifier "$PKG_VERSION" "PKG_VERSION" || return 1
	else
		PKG_NAME=${1:-}
		PKG_VERSION=${2:-}
		: "${PKG_NAME:?package name is required}"
		: "${PKG_VERSION:?package version is required}"
		validate_identifier "$PKG_NAME" "package name" || return 1
		validate_identifier "$PKG_VERSION" "package version" || return 1
	fi

	find_active_version() {
		local name=$1
		local state_file="$STATE_DIR/${name}.active"
		if [[ -r $state_file ]]; then
			cat "$state_file"
			return 0
		fi

		# Fallback: infer from symlink pointing into the package dir.
		# Parse symlink targets with literal Bash string operations to handle
		# all accepted identifiers (including special characters like | or [).
		# Verify against the actual package manifest to avoid false matches.
		# Packages are stored as PACKAGES_DIR/${name}/${version}/, so symlink
		# targets look like /path/to/PACKAGES_DIR/name/version/bin/tool.
		local candidate=""
		if [[ -d $PREFIX ]]; then
			while IFS= read -r symlink_target; do
				# Resolve symlink to absolute path. GNU stow creates relative symlinks,
				# so we need to resolve them to absolute paths for comparison.
				local absolute_target
				absolute_target=$(readlink -f "$symlink_target" 2>/dev/null) || continue

				# Find PACKAGES_DIR in the symlink target
				local packages_pattern="${PACKAGES_DIR}/$name/"
				if [[ $absolute_target == *"${packages_pattern}"* ]]; then
					# Remove everything up to and including PACKAGES_DIR/name/
					local remainder="${absolute_target##*"${packages_pattern}"}"
					# Extract version (everything up to the next /)
					local version_part="${remainder%%/*}"

					# Verify this version actually exists in PACKAGES_DIR with correct PKG_NAME
					# This prevents false matches from similar package names
					local pkg_dir="$PACKAGES_DIR/${name}/${version_part}"
					if [[ -d $pkg_dir && -r $pkg_dir/manifest.bash ]]; then
						# Source the manifest to verify PKG_NAME matches exactly
						local PKG_NAME=""
						local PKG_VERSION=""
						# shellcheck source=/dev/null
						if source "$pkg_dir/manifest.bash" 2>/dev/null && [[ $PKG_NAME == "$name" ]]; then
							candidate="$version_part"
							break
						fi
					fi
				fi
			done < <(find "$PREFIX" -type l -print 2>/dev/null)
		fi
		printf '%s' "$candidate"
	}

	# shellcheck disable=SC2329
	record_active_version() {
		local name=$1
		local version=$2

		mkdir -p "$STATE_DIR"
		echo "$version" >"$STATE_DIR/${name}.active"
	}

	# shellcheck disable=SC2329
	clear_active_version() {
		local name=$1

		rm -f "$STATE_DIR/${name}.active"
	}

	install_package() (
		local package_dir="$PACKAGES_DIR/${PKG_NAME}/${PKG_VERSION}"
		if [[ -e $package_dir ]]; then
			# Verify that the install marker (manifest) exists.
			# An interrupted installation may have the directory but not the manifest,
			# making the package unusable. Treat such cases as incomplete installations.
			if [[ -r $package_dir/manifest.bash ]]; then
				echo "note: $PKG_NAME $PKG_VERSION already installed" >&2
				return 0
			else
				echo "error: incomplete installation detected for $PKG_NAME $PKG_VERSION; removing" >&2
				rm -rf -- "$package_dir"
			fi
		fi
		: "${PKG_URL:?PKG_URL is required}"

		# shellcheck disable=SC2329 # invoked via EXIT trap
		cleanup_workdir() {
			rm -rf -- "$workdir"
		}
		# shellcheck disable=SC2329 # invoked via EXIT trap
		cleanup_package_dir() {
			rm -rf -- "$package_dir"
		}

		local workdir
		workdir="$(mktemp -d)"
		local archive="$workdir/$PKG_NAME.archive"
		local extracted="$workdir/extracted"

		# Clear any inherited EXIT trap (e.g. from bats) inside this subshell before
		# registering cleanup handlers so it doesn't fire prematurely when returning.
		trap - EXIT &&
			trap::append_handler_for_signal cleanup_workdir EXIT &&
			trap::append_handler_for_signal cleanup_package_dir EXIT &&
			mkdir -p "$extracted" &&
			package_manager_internal::run_step "create $PACKAGES_DIR" mkdir -p "$PACKAGES_DIR" &&
			package_manager_internal::run_step "download $PKG_URL" pkg_download_hook "$PKG_URL" "$archive" &&
			package_manager_internal::run_step "verify $PKG_NAME" pkg_verify_hook "$archive" "$PKG_CHECKSUM" &&
			package_manager_internal::run_step "extract $PKG_NAME" pkg_extract_hook "$archive" "$extracted" &&
			package_manager_internal::run_step "build $PKG_NAME" pkg_build_hook "$extracted" &&
			package_manager_internal::run_step "install $extracted to $package_dir" pkg_install_hook "$extracted" "$package_dir" &&
			package_manager_internal::run_step "copy $manifest to $package_dir" cp "$manifest" "$package_dir/manifest.bash" &&
			trap::remove_handler_for_signal cleanup_package_dir EXIT
	)

	activate() (
		local name=$1
		local version=$2
		local package_dir="$PACKAGES_DIR/${name}/${version}"

		# shellcheck source=/dev/null
		if ! source "$package_dir/manifest.bash"; then
			echo "error: could not source manifest for $name $version" >&2
			return 1
		fi

		package_manager_internal::run_step "activate $name $version to $PREFIX" pkg_activate_hook "$package_dir" "$PREFIX"
		local rc=$?
		if [[ $rc -ne 0 ]]; then
			# Rollback the activation if it fails
			# Call the hook directly without run_step to avoid DRY_RUN, since state already changed
			pkg_deactivate_hook "$package_dir" "$PREFIX" 2>/dev/null || true
			return "$rc"
		fi

		package_manager_internal::run_step "record active version $name --> $version" record_active_version "$name" "$version"
		rc=$?
		if [[ $rc -ne 0 ]]; then
			# Rollback the activation if recording the state fails
			# Call the hook directly without run_step to avoid DRY_RUN, since state already changed
			pkg_deactivate_hook "$package_dir" "$PREFIX" 2>/dev/null || true
			return "$rc"
		fi
	)

	deactivate() (
		local name=$1
		local version=$2
		local package_dir="$PACKAGES_DIR/${name}/${version}"

		# shellcheck source=/dev/null
		if ! source "$package_dir/manifest.bash"; then
			echo "error: could not source manifest for $name $version" >&2
			return 1
		fi

		package_manager_internal::run_step "deactivate $name $version from $PREFIX" pkg_deactivate_hook "$package_dir" "$PREFIX"
		local rc=$?

		# Always clear the active version marker, regardless of whether deactivation succeeded.
		# Deactivation is a cleanup operation that should not fail from the caller's perspective.
		# If the hook partially fails, we still want to mark the version as inactive so the
		# system doesn't believe it's still active. Log any errors but proceed with cleanup.
		package_manager_internal::run_step "clear active version $name" clear_active_version "$name"
		local clear_rc=$?

		# Return the deactivation result if it failed, otherwise the clear result
		if [[ $rc -ne 0 ]]; then
			return "$rc"
		fi
		return "$clear_rc"
	)

	activate_package() {
		local name=$PKG_NAME
		local version=$PKG_VERSION
		local active_version
		active_version="$(find_active_version "${name}")"

		if [[ $active_version == "$version" ]]; then
			echo "note: $name $active_version is already activated" >&2
			return 0
		fi

		if ! [[ -z $active_version ]]; then
			echo "error: $name $active_version is already activated" >&2
			return 1
		fi

		activate "$name" "$version"
	}

	switch_with_rollback() {
		local name=$PKG_NAME
		local new_version=$PKG_VERSION
		local old_version
		old_version="$(find_active_version "${PKG_NAME}")"

		if [[ $new_version == "$old_version" ]]; then
			echo "note: $name $new_version already installed and activated" >&2
			return 0
		fi

		local new_package_dir="$PACKAGES_DIR/${name}/${new_version}"
		if [[ ! -r "$new_package_dir/manifest.bash" ]]; then
			echo "error: $name $new_version is not installed" >&2
			return 1
		fi

		if [[ -n $old_version ]]; then
			if deactivate "$name" "$old_version"; then
				:
			else
				local rc=$?
				echo "error: failed to deactivate previous version $old_version (rc=$rc)" >&2
				return "$rc"
			fi
		fi

		if activate "$name" "$new_version"; then
			return 0
		else
			local rc=$?
			echo "error: activation of $new_version failed (rc=$rc); attempting rollback..." >&2
			if ! deactivate "$name" "$new_version"; then
				echo "warning: could not cleanly deactivate version $new_version" >&2
			fi

			if [[ -n $old_version ]]; then
				if activate "$name" "$old_version"; then
					echo "rollback succeeded: restored $old_version" >&2
				else
					echo "rollback failed: could not restore $old_version" >&2
					return 70
				fi
			fi
			return "$rc"
		fi
	}

	deactivate_package() {
		local name=$PKG_NAME
		local version=$PKG_VERSION
		local active_version
		active_version="$(find_active_version "${name}")"

		if [[ -z $active_version ]]; then
			echo "note: $name is not currently activated" >&2
			return 0
		fi

		if [[ $active_version != "$version" ]]; then
			echo "error: active version of $name is $active_version, not $version" >&2
			return 1
		fi

		deactivate "$name" "$version"
	}

	uninstall_package() {
		local name=$PKG_NAME
		local version=$PKG_VERSION
		local package_dir="$PACKAGES_DIR/${name}/${version}"
		local active_version
		active_version="$(find_active_version "${name}")"

		if [[ $active_version == "$version" ]]; then
			echo "error: cannot uninstall $name active version $version; deactivate it first" >&2
			return 1
		fi

		if [[ ! -e $package_dir && ! -L $package_dir ]]; then
			return 0
		fi

		# shellcheck source=/dev/null
		if ! source "$package_dir/manifest.bash"; then
			echo "error: could not source manifest for $name $version" >&2
			return 1
		fi

		package_manager_internal::run_step "uninstall $name $version" pkg_uninstall_hook "$package_dir" &&
			package_manager_internal::run_step "remove $package_dir" rm -rf -- "$package_dir"
	}

	case "$action" in
	install)
		install_package
		;;
	activate)
		activate_package
		;;
	switch)
		switch_with_rollback
		;;
	deactivate)
		deactivate_package
		;;
	uninstall)
		uninstall_package
		;;
	esac
)
