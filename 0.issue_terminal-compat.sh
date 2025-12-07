#!/usr/bin/env bash

# SCRIPT_DIR="$(dirname "${BASH_SOURCE[0]}")"

[ "$1" = "-e" ] && shift
exec xdg-terminal-exec "$@"

