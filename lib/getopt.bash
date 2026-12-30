# shellcheck shell=bash
# This script is a small wrapper around the 'getopt' tool and is designed to be sourced by
# other scripts rather than executed directly. To use it from your own script, source it
# with the short options, long options, program name, and program arguments as arguments
# to this script.  This script uses getopt to parse the arguments to your script ($@) and
# puts them into a canonical order that can be iterated over in order to implement higher
# level logic and that reads option/argument values.
#
# Usage example:
#
#   #!/usr/bin/env bash
#
#   source "$BASH_LIB_DIR/getopt.bash" "ho:" "help,opt:" "$0" "$@"
#
#   while true; do
#       opt=$1
#       shift
#       case "$opt" in
#           -h|--help)
#               echo "Usage: $0 [-h|--help] [-o|--opt]"
#               exit 0
#               ;;
#           -o|--opt)
#               option_value="$1"
#               shift
#               ;;
#           --)
#               break
#               ;;
#           *)
#               echo "Error: getopt was configured incorrectly."
#               echo "Error: Contact the author of '$0'"
#               exit 3
#               ;;
#       esac
#   done
#
#   # do stuff
#   echo "option was set to: $option_value"
#   echo "non-option arguments: $@"

# ignore errexit with `&& true`
getopt --test >/dev/null 2>&1 && true
if [ $? -ne 4 ]; then
	echo "This script requires 'getopt', but couldn't find it." >&2
	return 1
fi

getopt_internal::main() {
	local shortopts="$1"
	local longopts="$2"
	local progname="$3"
	shift 3

	# -temporarily store output to be able to check for errors
	# -use '--options' to activate quoting/enhanced mode
	# -pass arguments via '-- "$@"' to separate them correctly
	# -if getopt fails, it writes to stderr
	local getopt_output
	getopt_output=$(getopt -o "$shortopts" -l "$longopts" -n "$progname" -- "$@") || return 2
	printf "%s\n" "$getopt_output"
}

getopt_internal__OUTPUT=$(getopt_internal::main "$@") || {
	unset -f getopt_internal::main
	return 2
}

# read getopt’s output this way to handle the quoting right, and re-set the $@ arguments
# to be what getopt produced.
eval set -- "$getopt_internal__OUTPUT"

unset getopt_internal__OUTPUT
unset -f getopt_internal::main
