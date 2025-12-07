#!/usr/bin/env bash

# "$(dirname "${BASH_SOURCE[0]}")"

[ "$1" = "-e" ] && shift
# exec xdg-terminal-exec "$@"
# exec xdg-terminal-exec -- "$@"
# exec xdg-terminal-exec bash -c '"$@"' _ "$@"
eval exec xdg-terminal-exec "$@"

