#!/usr/bin/env bash
# xdg-wrapper.sh — Wrapper around xdg-terminal-exec for compatibility
# Usage: ./xdg-wrapper.sh [-e] <command> [args...]

# "$(dirname "${BASH_SOURCE[0]}")"

[ "$1" = "-e" ] && shift
exec xdg-terminal-exec "$@"
