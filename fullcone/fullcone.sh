#!/bin/sh

# The entry point the rc hooks, the cru job and the operator call.  The
# runtime is the static binary beside this file (source: runtime/).
exec "$(dirname "$0")/fullcone" "$@"
