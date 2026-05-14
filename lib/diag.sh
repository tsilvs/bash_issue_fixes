#!/usr/bin/env bash
# lib/diag.sh — Shared diagnostic output helpers
#
# Source this after setting:
#   PAD    (default 32)
#   WIDTH  (default 64)
#
# Provides: section, row, ok, warn, err, arrow, indent, gcount

: "${PAD:=32}"
: "${WIDTH:=64}"

_rule_line() {
	local w="${1:-$WIDTH}"
	local s=""
	while ((${#s} < w)); do s+="─"; done
	printf '%s\n' "$s"
}

section() {
	local idx="$1" title="$2"
	printf '\n\033[1;36m[%s/%s]\033[0m %s\n' "$idx" "$SECTIONS" "$title"
	_rule_line
}

row() { printf "  %-${PAD}s %s\n" "$1:" "${2:-(none)}"; }
ok() { printf "  %-${PAD}s \033[32m%s\033[0m\n" "$1:" "${2:-ok}"; }
warn() { printf "  %-${PAD}s \033[33m%s\033[0m\n" "$1:" "${2:-?}"; }
err() { printf "  %-${PAD}s \033[31m%s\033[0m\n" "$1:" "${2:-✗}"; }
arrow() { printf '    \033[90m→\033[0m %s\n' "$*"; }
indent() { sed 's/^/    /'; }
gcount() { grep -c "$1" <<<"${2:-}" 2>/dev/null || true; }
