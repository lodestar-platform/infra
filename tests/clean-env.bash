# shellcheck shell=bash
# Loaded at the top of every tests/*.bats (S94): a test reaches only stubs and its own settings, however it is run. A caller may export the
# run-wide variables (`V=1 make check` exports INFRA_VERBOSE=1), and they would change what a script prints; a test that wants one sets it itself.
# GITHUB_ACTIONS and CI stay as they are: the both-ways runs depend on them.
unset INFRA_VERBOSE INFRA_BANNER INFRA_ASCII DRY_RUN NO_COLOR
