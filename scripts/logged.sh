# shellcheck shell=bash
# The logged helper for docs/next-steps.md. Source it in each new terminal,
# from the top of the repository (bash or zsh):
#
#   source scripts/logged.sh
#   logged 03-lint.log make lint STRICT=1
#
# Runs the command and writes everything it prints, errors included, to
# logs/<name>, while still showing it in the terminal. The log starts with the
# time, the commit and the command, and ends with the exit status, so it can
# be checked later without running anything again. Running a step again
# overwrites its log. logs/ is in .gitignore.

mkdir -p logs

logged() {
    local log="logs/$1"
    shift
    {
        printf '# %s  commit %s\n$ %s\n\n' "$(date -Is)" "$(git rev-parse --short HEAD)" "$*"
        "$@"
        printf '\n# exit status: %s\n' "$?"
    } 2>&1 | tee "$log"
}
