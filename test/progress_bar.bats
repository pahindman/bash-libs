bats_require_minimum_version 1.5.0

setup() {
	load 'test_helper/bats-support/load'
	load 'test_helper/bats-assert/load'

	LINES=24
	COLUMNS=80
	BASH_LIB_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/../lib" >/dev/null 2>&1 && pwd)"
}

teardown() {
	:
}

do_work() {
	local time=0.01
	local total_work=10
	local i
	for ((i = 0; i < total_work; i++)); do
		sleep "$time"
		progress_bar::update -c "work done " -n "$i" -t "$total_work" >&2
	done
	progress_bar::update -c "work done " -n "$total_work" -t "$total_work" >&2
	echo "did some work"
}

do_work_with_margin_progress_bar() {
	# shellcheck source=lib/progress_bar.bash
	source "$BASH_LIB_DIR/progress_bar.bash"
	progress_bar::start
	do_work
	progress_bar::stop
}

bad_option_to_update() {
	# shellcheck source=lib/progress_bar.bash
	source "$BASH_LIB_DIR/progress_bar.bash"
	progress_bar::start
	progress_bar::update -x -c "work done " -n "1" -t "10" >&2
}

missing_arg_to_update() {
	# shellcheck source=lib/progress_bar.bash
	source "$BASH_LIB_DIR/progress_bar.bash"
	progress_bar::start
	progress_bar::update -c "work done " -n "1" -t "10" -b >&2
}

missing_num_arg_to_update() {
	# shellcheck source=lib/progress_bar.bash
	source "$BASH_LIB_DIR/progress_bar.bash"
	progress_bar::start
	progress_bar::update -c "work done " -t "10" >&2
}

missing_total_arg_to_update() {
	# shellcheck source=lib/progress_bar.bash
	source "$BASH_LIB_DIR/progress_bar.bash"
	progress_bar::start
	progress_bar::update -c "work done " -n "1" >&2
}

invalid_num_arg_to_update() {
	# shellcheck source=lib/progress_bar.bash
	source "$BASH_LIB_DIR/progress_bar.bash"
	progress_bar::start
	progress_bar::update -c "work done " -n "hi" -t "10" >&2
}

invalid_total_arg_to_update() {
	# shellcheck source=lib/progress_bar.bash
	source "$BASH_LIB_DIR/progress_bar.bash"
	progress_bar::start
	progress_bar::update -c "work done " -n "1" -t "hi" >&2
}

num_larger_than_total() {
	# shellcheck source=lib/progress_bar.bash
	source "$BASH_LIB_DIR/progress_bar.bash"
	progress_bar::start
	progress_bar::update -c "work done " -n "11" -t "10" >&2
}

zero_total() {
	# shellcheck source=lib/progress_bar.bash
	source "$BASH_LIB_DIR/progress_bar.bash"
	progress_bar::start
	progress_bar::update -c "work done " -n "10" -t "0" >&2
}

num_is_negative() {
	# shellcheck source=lib/progress_bar.bash
	source "$BASH_LIB_DIR/progress_bar.bash"
	progress_bar::start
	progress_bar::update -c "work done " -n "-1" -t "10" >&2
}

# bats file_tags=progress_bar,terminal,trap

@test "progress bar in margin runs without error" {
	run do_work_with_margin_progress_bar
	assert_success
}

@test "error if bad option to progress bar update" {
	run --separate-stderr bad_option_to_update
	assert_stderr --partial "bad option: x"
	refute_stderr --partial "work done"
	assert_failure
}

@test "error if missing argument to progress bar update" {
	run --separate-stderr missing_arg_to_update
	assert_stderr --partial "missing argument for 'b'"
	refute_stderr --partial "work done"
	assert_failure
}

@test "error if missing num arg to progress bar update" {
	run --separate-stderr missing_num_arg_to_update
	assert_stderr --partial "missing num argument"
	refute_stderr --partial "work done"
	assert_failure
}

@test "error if missing total arg to progress bar update" {
	run --separate-stderr missing_total_arg_to_update
	assert_stderr --partial "missing total argument"
	refute_stderr --partial "work done"
	assert_failure
}

@test "error if invalid num arg to progress bar update" {
	run --separate-stderr invalid_num_arg_to_update
	assert_stderr --partial "invalid num argument"
	refute_stderr --partial "work done"
	assert_failure
}

@test "error if invalid total arg to progress bar update" {
	run --separate-stderr invalid_total_arg_to_update
	assert_stderr --partial "invalid total argument"
	refute_stderr --partial "work done"
	assert_failure
}

@test "error if total arg to progress bar update is zero" {
	run --separate-stderr zero_total
	assert_stderr --partial "total argument must be greater than 0"
	refute_stderr --partial "work done"
	assert_failure
}

@test "error if num arg to progress bar update is negative" {
	run --separate-stderr num_is_negative
	assert_stderr --partial "num argument must be greater than or equal to 0"
	refute_stderr --partial "work done"
	assert_failure
}

@test "error if num arg larger than total arg to progress bar update" {
	run --separate-stderr num_larger_than_total
	assert_stderr --partial "num argument must be less than or equal to total"
	refute_stderr --partial "work done"
	assert_failure
}

@test "progress bar in margin prints caption" {
	run --separate-stderr do_work_with_margin_progress_bar
	assert_stderr --partial "work done"
}

@test "progress bar in margin does not prevent normal output" {
	run --separate-stderr do_work_with_margin_progress_bar
	assert_output "did some work"
}

@test "progress bar in margin prints complete progress" {
	run --separate-stderr do_work_with_margin_progress_bar
	assert_stderr --regexp ".*\(100%\).*\[.*\]"
}
