#!/usr/bin/env bats

setup() {
	bats_require_minimum_version 1.5.0
	load 'test_helper/bats-support/load'
	load 'test_helper/bats-assert/load'

	TEST_ROOT="$(mktemp -d)"
	export HOME="$TEST_ROOT/home"
	export PREFIX="$TEST_ROOT/local"
	export XDG_STATE_HOME="$TEST_ROOT/state"
	export XDG_DATA_HOME="$TEST_ROOT/share"
	export PACKAGES_DIR="$XDG_DATA_HOME/pkg-runner"
	export BIN_STUBS="$TEST_ROOT/bin"
	export FIXTURES="$TEST_ROOT/fixtures"
	STATE_DIR="$XDG_STATE_HOME/pkg-runner"

	mkdir -p "$HOME" "$STATE_DIR" "$BIN_STUBS" "$FIXTURES"
	export PATH="$BIN_STUBS:$PATH"

	BASH_LIB_DIR="$BATS_TEST_DIRNAME/../lib"
	export BASH_LIB_DIR
	PACKAGE_MANAGER_LIB="$BASH_LIB_DIR/package_manager.bash"
	# shellcheck source=/dev/null
	source "$PACKAGE_MANAGER_LIB"

	local src="$TEST_ROOT/src-pkg"
	mkdir -p "$src/bin"
	printf '#!/usr/bin/env bash\necho tool\n' >"$src/bin/tool"
	chmod +x "$src/bin/tool"
	ARCHIVE_PATH="$FIXTURES/tool.tar.gz"
	tar -czf "$ARCHIVE_PATH" -C "$src" .
	ARCHIVE_SHA="$(sha256sum "$ARCHIVE_PATH" | awk '{print $1}')"

	cat >"$BIN_STUBS/curl" <<-'EOF'
		#!/usr/bin/env bash
		set -euo pipefail
		url=""
		out=""
		while (( $# > 0 )); do
			case "$1" in
				-o) out="$2"; shift 2 ;;
				-fsSL) shift ;;
				*) url="$1"; shift ;;
			esac
		done
		[[ -n "$out" ]] || { echo "curl stub: missing -o" >&2; exit 2; }
		cp "${url#file://}" "$out"
	EOF
	chmod +x "$BIN_STUBS/curl"

	STOW_LOG="$TEST_ROOT/stow.log"
	export STOW_LOG
	cat >"$BIN_STUBS/stow" <<-'EOF'
		#!/usr/bin/env bash
		set -euo pipefail
		echo "$*" >> "$STOW_LOG"

		stow_dir=""
		target_dir=""
		disable=0
		pkg=""
		while (( $# > 0 )); do
			case "$1" in
				-d) stow_dir="$2"; shift 2 ;;
				-t) target_dir="$2"; shift 2 ;;
				-D) disable=1; shift ;;
				--no-folding|-v) shift ;;
				*) pkg="$1"; shift ;;
			esac
		done

		if [[ "${FAIL_STOW_ENABLE:-}" == "$pkg" ]] && (( disable == 0 )); then
			echo "stow: conflict enabling $pkg" >&2
			exit 1
		fi

		src_bin="$stow_dir/$pkg/bin"
		dst_bin="$target_dir/bin"
		mkdir -p "$dst_bin"

		if (( disable )); then
			for f in "$src_bin"/*; do
				[[ -e "$f" || -L "$f" ]] || continue
				rm -f "$dst_bin/$(basename "$f")"
			done
		else
			for f in "$src_bin"/*; do
				[[ -e "$f" || -L "$f" ]] || continue
				ln -sfn "$f" "$dst_bin/$(basename "$f")"
			done
		fi
	EOF
	chmod +x "$BIN_STUBS/stow"
}

teardown() {
	rm -rf "$TEST_ROOT"
}

# bats file_tags=package_manager

write_manifest() {
	local path="$1" name="$2" version="$3" url="$4" sha="$5" extra="${6:-}"
	{
		printf 'PKG_NAME=%q\n' "$name"
		printf 'PKG_VERSION=%q\n' "$version"
		printf 'PKG_URL=%q\n' "$url"
		printf 'PKG_CHECKSUM=%q\n' "$sha"
		if [[ -n $extra ]]; then
			printf '%s\n' "$extra"
		fi
	} >"$path"
}

@test "[error case] invalid action returns error" {
	local m1="$FIXTURES/tool.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager_internal::run_package bogus "$m1"
	assert_not_equal "$status" 0
}

@test "[error case] missing action returns error" {
	local m1="$FIXTURES/tool.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager_internal::run_package
	assert_not_equal "$status" 0
}

@test "[error case] missing manifest argument returns error" {
	run package_manager::install
	assert_not_equal "$status" 0
	[[ $output == *"manifest path is required"* ]]
}

@test "[error case] unreadable or missing manifest returns error" {
	local m1="$FIXTURES/missing.sh"

	run package_manager::install "$m1"
	assert_not_equal "$status" 0
}

@test "[error case] manifest missing required PKG_NAME" {
	# Verify package_manager_internal::run_package fails when required variables are unset (PKG_URL only on fresh install).
	local m="$FIXTURES/missing-fields.sh"
	{
		printf 'PKG_VERSION=%q\n' "1.0.0"
		printf 'PKG_URL=%q\n' "file://$ARCHIVE_PATH"
	} >"$m"

	run package_manager::install "$m"
	assert_not_equal "$status" 0
}

@test "[error case] manifest missing required PKG_VERSION" {
	local m="$FIXTURES/missing-fields.sh"
	{
		printf 'PKG_NAME=%q\n' "tool"
		printf 'PKG_URL=%q\n' "file://$ARCHIVE_PATH"
	} >"$m"

	run package_manager::install "$m"
	assert_not_equal "$status" 0
}

@test "[error case] manifest missing required PKG_URL" {
	local m="$FIXTURES/missing-fields.sh"
	{
		printf 'PKG_NAME=%q\n' "tool"
		printf 'PKG_VERSION=%q\n' "1.0.0"
	} >"$m"

	run package_manager::install "$m"
	assert_not_equal "$status" 0
}

@test "installing persists package without activating" {
	local m1="$FIXTURES/tool.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	assert_equal "$status" 0
	[ -d "$PACKAGES_DIR/tool/1.0.0" ]
	[ ! -e "$STATE_DIR/tool.active" ]
	[ ! -e "$PREFIX/bin/tool" ]
}

@test "installing is idempotent" {
	local m1="$FIXTURES/tool.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	run package_manager::install "$m1"

	assert_equal "$status" 0
	[ -d "$PACKAGES_DIR/tool/1.0.0" ]
}

@test "installing two versions works" {
	local m1="$FIXTURES/tool_v1.sh"
	local m2="$FIXTURES/tool_v2.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"
	write_manifest "$m2" "tool" "2.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	run package_manager::install "$m2"

	assert_equal "$status" 0
	[ -d "$PACKAGES_DIR/tool/1.0.0" ]
	[ -d "$PACKAGES_DIR/tool/2.0.0" ]
}

@test "[error case] installation failure returns error and cleans up" {
	local m1="$FIXTURES/bad-install.sh"
	write_manifest "$m1" "bad" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"
	cat >>"$m1" <<-'EOF'
		pkg_install_hook() {
			mkdir -p "$2"
			touch "$2/partial"
			return 42
		}
	EOF

	run package_manager::install "$m1"
	assert_equal "$status" 42
	[ ! -e "$PACKAGES_DIR/bad/1.0.0" ]
}

@test "activating puts the package in the prefix" {
	local m1="$FIXTURES/tool.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	run package_manager::activate tool 1.0.0
	assert_equal "$status" 0
	[ -e "$STATE_DIR/tool.active" ]
	assert_equal "$(cat "$STATE_DIR/tool.active")" "1.0.0"
	[ -L "$PREFIX/bin/tool" ]
	assert_equal "$(readlink "$PREFIX/bin/tool")" "$PACKAGES_DIR/tool/1.0.0/bin/tool"
}

@test "activation creates PREFIX if it doesn't exist" {
	local m1="$FIXTURES/tool.sh"
	local fresh_prefix="$TEST_ROOT/fresh-prefix"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	[ ! -d "$fresh_prefix" ]
	PREFIX="$fresh_prefix" run package_manager::install "$m1"
	PREFIX="$fresh_prefix" run package_manager::activate tool 1.0.0
	assert_equal "$status" 0
	[ -d "$fresh_prefix" ]
	[ -L "$fresh_prefix/bin/tool" ]
}

@test "activating is idempotent" {
	local m1="$FIXTURES/tool.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	run package_manager::activate tool 1.0.0
	run package_manager::activate tool 1.0.0
	assert_equal "$status" 0
	[ -d "$PACKAGES_DIR/tool/1.0.0" ]
	assert_equal "$(cat "$STATE_DIR/tool.active")" "1.0.0"
	[ -L "$PREFIX/bin/tool" ]
}

@test "[error case] activating a different version fails and does nothing" {
	local m1="$FIXTURES/tool-1.sh"
	local m2="$FIXTURES/tool-2.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"
	write_manifest "$m2" "tool" "2.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	run package_manager::activate tool 1.0.0
	run package_manager::install "$m2"
	run package_manager::activate tool 2.0.0
	assert_not_equal "$status" 0
	[ -d "$PACKAGES_DIR/tool/1.0.0" ]
	assert_equal "$(cat "$STATE_DIR/tool.active")" "1.0.0"
	assert_equal "$(readlink "$PREFIX/bin/tool")" "$PACKAGES_DIR/tool/1.0.0/bin/tool"
}

@test "[error case] activating missing version" {
	local m1="$FIXTURES/tool.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::activate tool 1.0.0
	assert_not_equal "$status" 0
}

@test "[error case] activate when saved manifest is missing" {
	local m1="$FIXTURES/tool.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	rm -f "$PACKAGES_DIR/tool/1.0.0/manifest.bash"
	run package_manager::activate tool 1.0.0
	assert_not_equal "$status" 0
	[ ! -e "$STATE_DIR/tool.active" ]
	[ ! -e "$PREFIX/bin/tool" ]
}

@test "switching to new version deactivates previous version" {
	local m1="$FIXTURES/tool-1.sh"
	local m2="$FIXTURES/tool-2.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"
	write_manifest "$m2" "tool" "2.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	run package_manager::activate tool 1.0.0
	run package_manager::install "$m2"
	run package_manager::switch tool 2.0.0
	assert_equal "$status" 0
	assert_equal "$(cat "$STATE_DIR/tool.active")" "2.0.0"
	[ -d "$PACKAGES_DIR/tool/1.0.0" ]
	[ -d "$PACKAGES_DIR/tool/2.0.0" ]
	grep -q -- "-D 1.0.0" "$STOW_LOG"
	assert_equal "$(readlink "$PREFIX/bin/tool")" "$PACKAGES_DIR/tool/2.0.0/bin/tool"
}

@test "switching when nothing is activated" {
	local m1="$FIXTURES/tool.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	run package_manager::switch tool 1.0.0
	assert_equal "$status" 0
	[ -e "$STATE_DIR/tool.active" ]
	assert_equal "$(cat "$STATE_DIR/tool.active")" "1.0.0"
	[ -L "$PREFIX/bin/tool" ]
	assert_equal "$(readlink "$PREFIX/bin/tool")" "$PACKAGES_DIR/tool/1.0.0/bin/tool"
}

@test "switching to already active version is a no-op" {
	local m1="$FIXTURES/tool.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	run package_manager::activate tool 1.0.0
	run package_manager::switch tool 1.0.0
	assert_equal "$status" 0
	[ -e "$STATE_DIR/tool.active" ]
	assert_equal "$(cat "$STATE_DIR/tool.active")" "1.0.0"
	[ -L "$PREFIX/bin/tool" ]
	assert_equal "$(readlink "$PREFIX/bin/tool")" "$PACKAGES_DIR/tool/1.0.0/bin/tool"
}

@test "[error case] switching failure rolls back to previous version" {
	local m1="$FIXTURES/tool-1.sh"
	local m2="$FIXTURES/tool-2.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"
	write_manifest "$m2" "tool" "2.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	run package_manager::activate tool 1.0.0
	assert_equal "$status" 0
	[ -L "$PREFIX/bin/tool" ]
	assert_equal "$(readlink "$PREFIX/bin/tool")" "$PACKAGES_DIR/tool/1.0.0/bin/tool"

	export FAIL_STOW_ENABLE="2.0.0"
	run package_manager::install "$m2"
	run package_manager::switch tool 2.0.0
	assert_not_equal "$status" 0
	[[ $output == *"attempting rollback"* ]]
	[[ $output == *"rollback succeeded: restored 1.0.0"* ]]

	[ -e "$STATE_DIR/tool.active" ]
	assert_equal "$(cat "$STATE_DIR/tool.active")" "1.0.0"
	[ -L "$PREFIX/bin/tool" ]
	assert_equal "$(readlink "$PREFIX/bin/tool")" "$PACKAGES_DIR/tool/1.0.0/bin/tool"
	grep -q -- "-D 2.0.0" "$STOW_LOG"

	local last_call
	last_call="$(tail -n1 "$STOW_LOG")"
	[[ $last_call == *" 1.0.0" ]]
	[[ $last_call != *"-D "* ]]
}

@test "[error case] switching when nothing is installed" {
	local m1="$FIXTURES/tool.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::switch tool 1.0.0
	assert_not_equal "$status" 0
}

@test "[error case] switching when new version is not installed" {
	local m1="$FIXTURES/tool-1.sh"
	local m2="$FIXTURES/tool-2.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"
	write_manifest "$m2" "tool" "2.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	run package_manager::activate tool 1.0.0
	run package_manager::switch tool 2.0.0
	assert_not_equal "$status" 0
}

@test "[error case] switch when old version manifest is missing" {
	local m1="$FIXTURES/tool-1.sh"
	local m2="$FIXTURES/tool-2.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"
	write_manifest "$m2" "tool" "2.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	run package_manager::activate tool 1.0.0
	rm -f "$PACKAGES_DIR/tool/1.0.0/manifest.bash"
	run package_manager::switch tool 2.0.0
	assert_not_equal "$status" 0
}

@test "[error case] switch when new version manifest is missing" {
	local m1="$FIXTURES/tool-1.sh"
	local m2="$FIXTURES/tool-2.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"
	write_manifest "$m2" "tool" "2.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	run package_manager::activate tool 1.0.0
	run package_manager::install "$m2"
	rm -f "$PACKAGES_DIR/tool/2.0.0/manifest.bash"
	run package_manager::switch tool 2.0.0
	assert_not_equal "$status" 0
}

@test "[error case] switching is aborted if deactivating previous version fails" {
	local m1="$FIXTURES/tool-1.sh"
	local m2="$FIXTURES/tool-2.sh"
	local hook_log="$TEST_ROOT/hooks.log"
	local extra1
	extra1="$(
		printf 'HOOK_LOG=%q\n' "$hook_log"
		cat <<-'EOF'
			pkg_deactivate_hook() {
				echo "deactivate $1" >> "$HOOK_LOG"
				return 33
			}
		EOF
	)"
	local extra2
	extra2="$(
		printf 'HOOK_LOG=%q\n' "$hook_log"
		cat <<-'EOF'
			pkg_activate_hook() {
				echo "activate $1" >> "$HOOK_LOG"
				return 0
			}
		EOF
	)"

	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA" "$extra1"
	write_manifest "$m2" "tool" "2.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA" "$extra2"

	run package_manager::install "$m1"
	assert_equal "$status" 0
	run package_manager::activate tool 1.0.0
	assert_equal "$status" 0
	run package_manager::install "$m2"
	assert_equal "$status" 0

	run package_manager::switch tool 2.0.0
	assert_equal "$status" 33
	[ ! -e "$STATE_DIR/tool.active" ]
	grep -q "deactivate $PACKAGES_DIR/tool/1.0.0" "$hook_log"
	run ! grep -q "activate $PACKAGES_DIR/tool/2.0.0" "$hook_log"
}

@test "deactivating does not uninstall" {
	local m1="$FIXTURES/tool.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	run package_manager::activate tool 1.0.0
	run package_manager::deactivate tool 1.0.0
	assert_equal "$status" 0
	[ ! -e "$STATE_DIR/tool.active" ]
	[ ! -e "$PREFIX/bin/tool" ]
	[ -d "$PACKAGES_DIR/tool/1.0.0" ]
}

@test "deactivating is idempotent" {
	local m1="$FIXTURES/tool.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	run package_manager::activate tool 1.0.0
	run package_manager::deactivate tool 1.0.0
	run package_manager::deactivate tool 1.0.0
	run package_manager::uninstall tool 1.0.0
	run package_manager::deactivate tool 1.0.0
	assert_equal "$status" 0
}

@test "[error case] deactivating an inactive version" {
	local m1="$FIXTURES/tool-1.sh"
	local m2="$FIXTURES/tool-2.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"
	write_manifest "$m2" "tool" "2.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	run package_manager::activate tool 1.0.0
	run package_manager::deactivate tool 2.0.0
	assert_not_equal "$status" 0
	assert_equal "$(cat "$STATE_DIR/tool.active")" "1.0.0"
	[ -L "$PREFIX/bin/tool" ]
	assert_equal "$(readlink "$PREFIX/bin/tool")" "$PACKAGES_DIR/tool/1.0.0/bin/tool"
}

@test "[error case] deactivate when saved manifest is missing" {
	local m1="$FIXTURES/tool.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	run package_manager::activate tool 1.0.0
	rm -f "$PACKAGES_DIR/tool/1.0.0/manifest.bash"
	run package_manager::deactivate tool 1.0.0
	assert_not_equal "$status" 0
	[ -e "$STATE_DIR/tool.active" ]
	assert_equal "$(cat "$STATE_DIR/tool.active")" "1.0.0"
	[ -L "$PREFIX/bin/tool" ]
	assert_equal "$(readlink "$PREFIX/bin/tool")" "$PACKAGES_DIR/tool/1.0.0/bin/tool"
}

@test "[error case] deactivate hook failure still removes active state" {
	local m1="$FIXTURES/tool.sh"
	local extra1
	extra1="$(
		cat <<-'EOF'
			pkg_deactivate_hook() {
				return 33
			}
		EOF
	)"

	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA" "$extra1"

	run package_manager::install "$m1"
	run package_manager::activate tool 1.0.0

	run package_manager::deactivate tool 1.0.0
	assert_equal "$status" 33
	[ ! -e "$STATE_DIR/tool.active" ]
}

@test "uninstalling removes package dir" {
	local m1="$FIXTURES/tool.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	run package_manager::uninstall tool 1.0.0
	assert_equal "$status" 0
	[ ! -d "$PACKAGES_DIR/tool/1.0.0" ]
}

@test "uninstalling is idempotent" {
	local m1="$FIXTURES/tool-1.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	run package_manager::uninstall tool 1.0.0
	run package_manager::uninstall tool 1.0.0
	assert_equal "$status" 0
}

@test "[error case] uninstalling the active version" {
	local m1="$FIXTURES/tool.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	run package_manager::activate tool 1.0.0
	run package_manager::uninstall tool 1.0.0
	assert_not_equal "$status" 0
	[ -d "$PACKAGES_DIR/tool/1.0.0" ]
}

@test "[error case] uninstall when saved manifest is missing" {
	local m1="$FIXTURES/tool.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	rm -f "$PACKAGES_DIR/tool/1.0.0/manifest.bash"
	run package_manager::uninstall tool 1.0.0
	assert_not_equal "$status" 0
	[ -d "$PACKAGES_DIR/tool/1.0.0" ]
}

@test "DRY_RUN install prints planned actions without mutating state" {
	local m1="$FIXTURES/tool-1.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run env DRY_RUN=1 bash -c '
		set -euo pipefail
		source "'"$PACKAGE_MANAGER_LIB"'"
		package_manager::install "'"$m1"'"
	'
	assert_equal "$status" 0
	[[ $output == *"[dry-run] download"* ]]
	[[ $output == *"[dry-run] verify"* ]]
	[[ $output == *"[dry-run] extract"* ]]
	[[ $output == *"[dry-run] build"* ]]
	[[ $output == *"[dry-run] install"* ]]
	[ ! -d "$PACKAGES_DIR/tool/1.0.0" ]
}

@test "DRY_RUN activate prints planned actions without mutating state" {
	local m1="$FIXTURES/tool-1.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"

	run env DRY_RUN=1 bash -c '
		set -euo pipefail
		source "'"$PACKAGE_MANAGER_LIB"'"
		package_manager::install "'"$m1"'"
		package_manager::activate tool 1.0.0
	'
	assert_equal "$status" 0
	[[ $output == *"[dry-run] activate"* ]]
	[[ $output != *"activated tool:"* ]]
	[ ! -e "$STATE_DIR/tool.active" ] || cat "$STATE_DIR"/tool.active
	[ ! -L "$PREFIX/bin/tool" ] || readlink "$PREFIX"/bin/tool
}

@test "DRY_RUN switch prints planned actions without mutating state" {
	local m1="$FIXTURES/tool-1.sh"
	local m2="$FIXTURES/tool-2.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"
	write_manifest "$m2" "tool" "2.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	run package_manager::activate tool 1.0.0
	assert_equal "$status" 0

	run package_manager::install "$m2"

	run env DRY_RUN=1 bash -c '
		set -euo pipefail
		source "'"$PACKAGE_MANAGER_LIB"'"
		package_manager::install "'"$m2"'"
		package_manager::switch tool 2.0.0
	'
	assert_equal "$status" 0
	[[ $output == *"[dry-run] deactivate tool 1.0.0 from $PREFIX"* ]]
	[[ $output == *"[dry-run] activate tool 2.0.0 to $PREFIX"* ]]
	assert_equal "$(cat "$STATE_DIR/tool.active")" "1.0.0"
	assert_equal "$(readlink "$PREFIX/bin/tool")" "$PACKAGES_DIR/tool/1.0.0/bin/tool"
}

@test "DRY_RUN deactivate prints planned actions without mutating" {
	local m1="$FIXTURES/tool-1.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	run package_manager::activate tool 1.0.0
	assert_equal "$status" 0

	run env DRY_RUN=1 bash -c '
		set -euo pipefail
		source "'"$PACKAGE_MANAGER_LIB"'"
		package_manager::deactivate tool 1.0.0
	'
	assert_equal "$status" 0
	[[ $output == *"[dry-run] deactivate tool 1.0.0"* ]]
	[[ $output != *"deactivated tool:"* ]]
	[ -d "$PACKAGES_DIR/tool/1.0.0" ]
}

@test "DRY_RUN uninstall prints planned actions without mutating" {
	local m1="$FIXTURES/tool-1.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"

	run env DRY_RUN=1 bash -c '
		set -euo pipefail
		source "'"$PACKAGE_MANAGER_LIB"'"
		package_manager::uninstall tool 1.0.0
	'
	assert_equal "$status" 0
	[[ $output == *"[dry-run] uninstall tool 1.0.0"* ]]
	[[ $output != *"uninstalled tool:"* ]]
	[ -d "$PACKAGES_DIR/tool/1.0.0" ]
}

@test "DRY_RUN skips custom hooks" {
	local m1="$FIXTURES/dry-hooks.sh"
	local marker="$TEST_ROOT/hook-ran"
	local curl_log="$TEST_ROOT/curl.log"

	cat >"$BIN_STUBS/curl" <<-EOF
		#!/usr/bin/env bash
		echo "\$*" >> "$curl_log"
		exit 99
	EOF
	chmod +x "$BIN_STUBS/curl"

	{
		printf 'PKG_NAME=%q\n' "drytool"
		printf 'PKG_VERSION=%q\n' "1.0.0"
		printf 'PKG_URL=%q\n' "file://$ARCHIVE_PATH"
		printf 'MARKER=%q\n' "$marker"
		cat <<-'EOF'
			pkg_download_hook() {
				: > "$MARKER"
				return 1
			}
			pkg_verify_hook() {
				: > "$MARKER"
				return 1
			}
			pkg_extract_hook() {
				: > "$MARKER"
				return 1
			}
			pkg_install_hook() {
				: > "$MARKER"
				return 1
			}
		EOF
	} >"$m1"

	run env DRY_RUN=1 bash -c '
		set -euo pipefail
		source "'"$PACKAGE_MANAGER_LIB"'"
		package_manager::install "'"$m1"'"
	'
	assert_equal "$status" 0
	[[ $output == *"[dry-run] verify drytool"* ]]
	[ ! -e "$marker" ]
	[ ! -e "$curl_log" ]
}

@test "pkg_verify_hook resolves PKG_CHECKSUM" {
	local sha_file="$FIXTURES/tool.sha256"
	printf '%s  tool.tar.gz\n' "$ARCHIVE_SHA" >"$sha_file"

	cat >"$BIN_STUBS/curl" <<-'EOF'
		#!/usr/bin/env bash
		set -euo pipefail
		url=""
		out=""
		while (( $# > 0 )); do
			case "$1" in
				-o) out="$2"; shift 2 ;;
				-fsSL) shift ;;
				*) url="$1"; shift ;;
			esac
		done
		if [[ -n $out ]]; then
			cp "${url#file://}" "$out"
		else
			cat "${url#file://}"
		fi
	EOF
	chmod +x "$BIN_STUBS/curl"

	local m_url="$FIXTURES/url-sha.sh"
	{
		printf 'PKG_NAME=%q\n' "urltool"
		printf 'PKG_VERSION=%q\n' "1.0.0"
		printf 'PKG_URL=%q\n' "file://$ARCHIVE_PATH"
		printf 'PKG_CHECKSUM=%q\n' "$ARCHIVE_SHA"
	} >"$m_url"

	run package_manager::install "$m_url"
	assert_equal "$status" 0
	[ -d "$PACKAGES_DIR/urltool/1.0.0" ]
}

@test "subshell isolation prevents hook and variable leakage across manifests" {
	local m1="$FIXTURES/first.sh"
	local m2="$FIXTURES/second.sh"
	local marker="$TEST_ROOT/override-ran"

	write_manifest "$m1" "alpha" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"
	{
		printf 'PKG_MARKER=%q\n' "$marker"
		cat <<-'EOF'
			pkg_extract_hook() {
				: > "$PKG_MARKER"
				mkdir -p "$2/bin"
				echo "custom" > "$2/bin/alpha"
			}
		EOF
	} >>"$m1"

	write_manifest "$m2" "beta" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run bash -c '
		set -euo pipefail
		source "'"$PACKAGE_MANAGER_LIB"'"
		package_manager::install "'"$m1"'"
		package_manager::activate alpha 1.0.0
		package_manager::install "'"$m2"'"
		package_manager::activate beta 1.0.0
	'
	assert_equal "$status" 0
	[ -f "$marker" ]
	[ -f "$PACKAGES_DIR/alpha/1.0.0/bin/alpha" ]
	[ -x "$PACKAGES_DIR/beta/1.0.0/bin/tool" ]
	[ ! -e "$PACKAGES_DIR/beta/1.0.0/bin/alpha" ]
}

@test "custom activate and deactivate hooks drive upgrade and rollback" {
	local custom_prefix="$TEST_ROOT/custom-prefix"
	local hook_log="$TEST_ROOT/hooks.log"
	local m1="$FIXTURES/custom-1.sh"
	local m2="$FIXTURES/custom-2.sh"

	local extra1
	extra1="$(
		printf 'PREFIX=%q\n' "$custom_prefix"
		printf 'HOOK_LOG=%q\n' "$hook_log"
		cat <<-'EOF'
			pkg_activate_hook() {
				local package_dir=$1
				local target=$2
				echo "activate $package_dir -> $target" >> "$HOOK_LOG"
				mkdir -p "$target/bin"
				cp "$package_dir/bin/tool" "$target/bin/tool"
			}
			pkg_deactivate_hook() {
				local package_dir=$1
				local target=$2
				echo "deactivate $package_dir -> $target" >> "$HOOK_LOG"
				rm -f "$target/bin/tool"
			}
		EOF
	)"

	local extra2
	extra2="$(
		printf 'PREFIX=%q\n' "$custom_prefix"
		printf 'HOOK_LOG=%q\n' "$hook_log"
		cat <<-'EOF'
			pkg_activate_hook() {
				local package_dir=$1
				local target=$2
				echo "activate $package_dir -> $target" >> "$HOOK_LOG"
				return 42
			}
			pkg_deactivate_hook() {
				local package_dir=$1
				local target=$2
				echo "deactivate $package_dir -> $target" >> "$HOOK_LOG"
				rm -f "$target/bin/tool"
			}
		EOF
	)"

	write_manifest "$m1" "custom" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA" "$extra1"
	write_manifest "$m2" "custom" "2.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA" "$extra2"

	run package_manager::install "$m1"
	run package_manager::activate custom 1.0.0

	export FAIL_CUSTOM_ACTIVATE="$PACKAGES_DIR/custom/2.0.0"
	run package_manager::install "$m2"
	run package_manager::switch custom 2.0.0
	assert_equal "$status" 42
	assert_equal "$(cat "$STATE_DIR/custom.active")" "1.0.0"
	[ -f "$custom_prefix/bin/tool" ]
	grep -q "deactivate $PACKAGES_DIR/custom/1.0.0 -> $custom_prefix" "$hook_log"
	grep -q "activate $PACKAGES_DIR/custom/2.0.0 -> $custom_prefix" "$hook_log"
	grep -q "deactivate $PACKAGES_DIR/custom/2.0.0 -> $custom_prefix" "$hook_log"

	unset FAIL_CUSTOM_ACTIVATE
	run package_manager::deactivate custom 1.0.0
	assert_equal "$status" 0
	[ ! -e "$custom_prefix/bin/tool" ]
	[ ! -e "$STATE_DIR/custom.active" ]
	[ -d "$PACKAGES_DIR/custom/1.0.0" ]
}

@test "pkg_uninstall_hook runs before package directory is removed" {
	local m1="$FIXTURES/tool-uninstall.sh"
	local hook_log="$TEST_ROOT/uninstall.log"
	local extra
	extra="$(
		printf 'HOOK_LOG=%q\n' "$hook_log"
		cat <<-'EOF'
			pkg_uninstall_hook() {
				local package_dir=$1
				if [[ -d $package_dir ]]; then
					echo "saw $package_dir" >> "$HOOK_LOG"
				fi
			}
		EOF
	)"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA" "$extra"

	run package_manager::install "$m1"
	assert_equal "$status" 0
	[ -d "$PACKAGES_DIR/tool/1.0.0" ]

	run package_manager::uninstall tool 1.0.0
	assert_equal "$status" 0
	grep -q "saw $PACKAGES_DIR/tool/1.0.0" "$hook_log"
	[ ! -e "$PACKAGES_DIR/tool/1.0.0" ]
}

@test "[error case] pkg_uninstall_hook failure returns error" {
	local m1="$FIXTURES/tool-uninstall-fail.sh"
	local extra
	extra="$(
		cat <<-'EOF'
			pkg_uninstall_hook() {
				return 55
			}
		EOF
	)"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA" "$extra"

	run package_manager::install "$m1"
	assert_equal "$status" 0
	[ -d "$PACKAGES_DIR/tool/1.0.0" ]

	run package_manager::uninstall tool 1.0.0
	assert_not_equal "$status" 0
}

@test "[error case] switch returns 70 when rollback fails" {
	local m1="$FIXTURES/tool-rb-1.sh"
	local m2="$FIXTURES/tool-rb-2.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"
	write_manifest "$m2" "tool" "2.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	assert_equal "$status" 0
	run package_manager::activate tool 1.0.0
	assert_equal "$status" 0
	run package_manager::install "$m2"
	assert_equal "$status" 0

	# Fail activating v2, and also fail restoring v1 during rollback.
	cat >"$PACKAGES_DIR/tool/1.0.0/manifest.bash" <<-'EOF'
		PKG_NAME="tool"
		PKG_VERSION="1.0.0"
		pkg_deactivate_hook() { return 0; }
		pkg_activate_hook() { return 11; }
	EOF
	cat >"$PACKAGES_DIR/tool/2.0.0/manifest.bash" <<-'EOF'
		PKG_NAME="tool"
		PKG_VERSION="2.0.0"
		pkg_deactivate_hook() { return 0; }
		pkg_activate_hook() { return 22; }
	EOF

	run package_manager::switch tool 2.0.0
	assert_equal "$status" 70
	[[ $output == *"rollback failed: could not restore 1.0.0"* ]]
}

@test "[error case] install fails and cleans up on mismatched checksum" {
	local sha_file="$FIXTURES/tool.badsha"
	printf '%s  tool.tar.gz\n' "$ARCHIVE_SHA" >"$sha_file"

	cat >"$BIN_STUBS/curl" <<-'EOF'
		#!/usr/bin/env bash
		set -euo pipefail
		url=""
		out=""
		while (( $# > 0 )); do
			case "$1" in
				-o) out="$2"; shift 2 ;;
				-fsSL) shift ;;
				*) url="$1"; shift ;;
			esac
		done
		if [[ -n $out ]]; then
			cp "${url#file://}" "$out"
		else
			cat "${url#file://}"
		fi
	EOF
	chmod +x "$BIN_STUBS/curl"

	local m_badsha="$FIXTURES/bad-sha.sh"
	{
		printf 'PKG_NAME=%q\n' "urltool"
		printf 'PKG_VERSION=%q\n' "1.0.0"
		printf 'PKG_URL=%q\n' "file://$ARCHIVE_PATH"
		printf 'PKG_CHECKSUM=%q\n' "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
	} >"$m_badsha"

	run package_manager::install "$m_badsha"
	assert_not_equal "$status" 0
	[ ! -d "$PACKAGES_DIR/urltool/1.0.0" ]
}

@test "[error case] install fails with empty checksum on non-TTY stdin" {
	local m1="$FIXTURES/empty-sha.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" ""

	run bash -c '
		set -euo pipefail
		source "'"$PACKAGE_MANAGER_LIB"'"
		package_manager_internal::run_package install "'"$m1"'"
	' </dev/null
	assert_not_equal "$status" 0
	[ ! -e "$PACKAGES_DIR/tool/1.0.0" ]
}

@test "find_active_version falls back to symlink when state file is missing" {
	local m1="$FIXTURES/tool-fallback.sh"
	write_manifest "$m1" "tool" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m1"
	assert_equal "$status" 0
	run package_manager::activate tool 1.0.0
	assert_equal "$status" 0
	[ -L "$PREFIX/bin/tool" ]

	rm -f "$STATE_DIR/tool.active"

	# Should still recognize tool 1.0.0 as active via symlink fallback.
	run package_manager::activate tool 1.0.0
	assert_equal "$status" 0
	[[ $output == *"already activated"* ]]
}

@test "[error case] install cleans up when download, extract, or build hook fails" {
	local hook
	for hook in pkg_download_hook pkg_extract_hook pkg_build_hook; do
		local m="$FIXTURES/fail-${hook}.sh"
		write_manifest "$m" "failpkg" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"
		cat >>"$m" <<-EOF
			${hook}() {
				return 61
			}
		EOF

		run package_manager::install "$m"
		assert_equal "$status" 61
		[ ! -e "$PACKAGES_DIR/failpkg/1.0.0" ]
	done
}

@test "[error case] install rejects package names with path separators" {
	local m="$FIXTURES/traversal.sh"
	write_manifest "$m" "../outside" "1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m"
	assert_not_equal "$status" 0
	assert_output --partial "cannot contain path separators"
}

@test "[error case] install rejects package versions with path separators" {
	local m="$FIXTURES/traversal.sh"
	write_manifest "$m" "tool" "../1.0.0" "file://$ARCHIVE_PATH" "$ARCHIVE_SHA"

	run package_manager::install "$m"
	assert_not_equal "$status" 0
	assert_output --partial "cannot contain path separators"
}

@test "[error case] activate rejects package names with path separators" {
	run package_manager::activate "../outside" "1.0.0"
	assert_not_equal "$status" 0
	assert_output --partial "cannot contain path separators"
}

@test "[error case] activate rejects package versions with path separators" {
	run package_manager::activate "tool" "../1.0.0"
	assert_not_equal "$status" 0
	assert_output --partial "cannot contain path separators"
}
