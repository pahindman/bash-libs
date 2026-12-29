setup() {
	load 'test_helper/bats-support/load'
	load 'test_helper/bats-assert/load'

	BASH_LIB_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/../lib" >/dev/null 2>&1 && pwd)"
}

teardown() {
	:
}

# bats file_tags=trap

@test "appending a handler for a signal that has no existing handlers works" {
	# shellcheck source=lib/trap.bash
	source "$BASH_LIB_DIR/trap.bash"
	trap::append_handler_for_signal first_test_handler EXIT
	run trap -p EXIT
	assert_output --partial "first_test_handler"
}

@test "appending a second handler works" {
	# shellcheck source=lib/trap.bash
	source "$BASH_LIB_DIR/trap.bash"
	trap::append_handler_for_signal first_test_handler EXIT
	trap::append_handler_for_signal second_test_handler EXIT
	run trap -p EXIT
	assert_output --partial "first_test_handler"
	assert_output --partial "second_test_handler"
}

@test "removing first handler works and leaves second handler intact" {
	# shellcheck source=lib/trap.bash
	source "$BASH_LIB_DIR/trap.bash"
	trap::append_handler_for_signal first_test_handler EXIT
	trap::append_handler_for_signal second_test_handler EXIT
	trap::remove_handler_for_signal first_test_handler EXIT
	run trap -p EXIT
	refute_output --partial "first_test_handler"
	assert_output --partial "second_test_handler"
}

@test "removing second handler works and leaves first handler intact" {
	# shellcheck source=lib/trap.bash
	source "$BASH_LIB_DIR/trap.bash"
	trap::append_handler_for_signal first_test_handler EXIT
	trap::append_handler_for_signal second_test_handler EXIT
	trap::remove_handler_for_signal second_test_handler EXIT
	run trap -p EXIT
	assert_output --partial "first_test_handler"
	refute_output --partial "second_test_handler"
}

@test "removing a handler that is not present is a no-op" {
	# shellcheck source=lib/trap.bash
	source "$BASH_LIB_DIR/trap.bash"
	trap::append_handler_for_signal first_test_handler EXIT
	trap::remove_handler_for_signal second_test_handler EXIT
	run trap -p EXIT
	assert_output --partial "first_test_handler"
	refute_output --partial "second_test_handler"
}

@test "appending another copy of first handler works" {
	# shellcheck source=lib/trap.bash
	source "$BASH_LIB_DIR/trap.bash"
	trap::append_handler_for_signal first_test_handler EXIT
	trap::append_handler_for_signal second_test_handler EXIT
	trap::append_handler_for_signal first_test_handler EXIT
	run trap -p EXIT
	assert_output --regexp ".*first_test_handler.*second_test_handler.*first_test_handler.*"
}

@test "removing middle handler works" {
	# shellcheck source=lib/trap.bash
	source "$BASH_LIB_DIR/trap.bash"
	trap::append_handler_for_signal first_test_handler EXIT
	trap::append_handler_for_signal second_test_handler EXIT
	trap::append_handler_for_signal first_test_handler EXIT
	trap::remove_handler_for_signal second_test_handler EXIT
	run trap -p EXIT
	assert_output --regexp ".*first_test_handler.*first_test_handler.*"
	refute_output --partial "second_test_handler"
}

@test "removing last matching duplicate handler works" {
	# shellcheck source=lib/trap.bash
	source "$BASH_LIB_DIR/trap.bash"
	trap::append_handler_for_signal first_test_handler EXIT
	trap::append_handler_for_signal second_test_handler EXIT
	trap::append_handler_for_signal first_test_handler EXIT
	trap::remove_handler_for_signal first_test_handler EXIT
	run trap -p EXIT
	assert_output --partial "first_test_handler;second_test_handler"
	refute_output --partial "second_test_handler;first_test_handler"
}

@test "adding handler with whitespace works" {
	# shellcheck source=lib/trap.bash
	source "$BASH_LIB_DIR/trap.bash"
	trap::append_handler_for_signal 'echo   "  hello"  ' EXIT
	run trap -p EXIT
	assert_output --partial 'echo   "  hello"  '
}

@test "removing handler with whitespace works" {
	# shellcheck source=lib/trap.bash
	source "$BASH_LIB_DIR/trap.bash"
	trap::append_handler_for_signal 'echo   "  hello"  ' EXIT
	trap::remove_handler_for_signal 'echo   "  hello"  ' EXIT
	run trap -p EXIT
	refute_output --partial 'echo   "  hello"  '
}

@test "removing handler with regex characters works" {
	# shellcheck source=lib/trap.bash
	source "$BASH_LIB_DIR/trap.bash"
	trap::append_handler_for_signal 'printf "%s" "[^a-z]*.txt"' EXIT
	trap::append_handler_for_signal second_test_handler EXIT
	trap::remove_handler_for_signal 'printf "%s" "[^a-z]*.txt"' EXIT
	run trap -p EXIT
	refute_output --partial 'printf "%s" "[^a-z]*.txt"'
	assert_output --partial "second_test_handler"
}

@test "appending and removing handler with single quotes works" {
	# shellcheck source=lib/trap.bash
	source "$BASH_LIB_DIR/trap.bash"
	trap::append_handler_for_signal "printf '%s' 'hello'" EXIT
	trap::append_handler_for_signal second_test_handler EXIT
	run trap_internal::get_handler_for_signal EXIT
	assert_output --partial "printf '%s' 'hello';second_test_handler"
	trap::remove_handler_for_signal "printf '%s' 'hello'" EXIT
	run trap_internal::get_handler_for_signal EXIT
	refute_output --partial "printf '%s' 'hello'"
	assert_output --partial "second_test_handler"
}
