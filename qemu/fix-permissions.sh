#!/usr/bin/env bash
# fix-permissions.sh — Fix QEMU/libvirt image permissions, SELinux contexts, and ACLs
# Usage: source fix-permissions.sh; qemu.permissions.fix [OPTIONS] path...
#
# WARN: VERY WIP!!!

qemu.permissions.fix() {
	local deps=(getenforce chcon semanage restorecon setfacl setfattr realpath ausearch id dirname)
	for d in "${deps[@]}"; do
		command -v "$d" >/dev/null 2>&1 || {
			echo "Error: dependency missing: $d" >&2
			return 127 2>/dev/null || exit 127
		}
	done

	local usage
	usage="$(cat <<-EOF
		Usage: ${FUNCNAME[0]} [OPTIONS] path...
		Fixes QEMU/libvirt image permissions, SELinux contexts, and qemu ACLs.

		Options:
			-h, --help          Show this help
			-v, --verbose       Verbose messages
			-d, --dry-run       Show actions without performing them
			--debug             Show permissions/SELinux debug info
	EOF
	)"

	local verbose=0
	local showhelp=0
	local dryrun=0
	local debug=0

	# Parse options
	while (("$#")) && [[ "$1" == -* ]]; do
		case "$1" in
		--verbose | -v)
			verbose=1
			shift
			;;
		--help | -h)
			showhelp=1
			shift
			;;
		--dry-run | -d)
			dryrun=1
			shift
			;;
		--debug)
			debug=1
			shift
			;;
		--)
			shift
			break
			;;
		*)
			echo "Unknown option: $1" >&2
			showhelp=1
			return 1
			;;
		esac
	done

	local paths=("$@")

	[[ ${#paths[@]} -eq 0 ]] && {
		echo "Error: path(s) required" >&2
		showhelp=1
		return 1
	}

	((showhelp)) && {
		echo -e "${usage}"
		return 0
	}

	run_cmd() {
		if ((dryrun)); then
			echo "DRY-RUN: $*"
		else
			"$@"
		fi
	}

	for path in "${paths[@]}"; do
		((verbose)) && echo "Processing $path"

		[[ ! -e "$path" ]] && {
			echo "Error: cannot access $path" >&2
			continue
		}

		local is_dir=0
		[[ -d "$path" ]] && is_dir=1

		((debug || dryrun)) && {
			echo "=== Permissions Debug for $path ==="
			local current="$path"
			while [[ "$current" != "/" ]]; do
				ls -ldZ "$current" 2>/dev/null || ls -ld "$current"
				current=$(dirname "$current")
			done
			ls -ldZ / 2>/dev/null || ls -ld /
			echo "SELinux status: $(getenforce 2>/dev/null || echo 'unknown')"
			echo "Recent QEMU denials:"
			sudo ausearch -m avc -ts recent 2>/dev/null | grep -i qemu || echo "  No recent denials"
		}

		# Fix permissions
		((verbose)) && echo "  Fixing permissions..."
		local user
		user=$(id -un)
		run_cmd sudo chown "$user:$user" "$path"
		if ((is_dir)); then
			run_cmd sudo chmod 755 "$path"
		else
			run_cmd sudo chmod 644 "$path"
			run_cmd sudo chmod a+r "$path"
		fi
		local parent
		parent=$(dirname "$path")
		while [[ "$parent" != "/" && "$parent" != "." ]]; do
			run_cmd sudo chmod 755 "$parent"
			parent=$(dirname "$parent")
		done

		# Fix SELinux
		((verbose)) && echo "  Fixing SELinux..."
		local rflag=""
		((is_dir)) && rflag="-R"
		run_cmd sudo chcon $rflag -t virt_image_t "$path"
		run_cmd sudo setfattr -x security.selinux "$path" 2>/dev/null || true
		run_cmd sudo semanage fcontext -d "/mnt/[^/]*/.*" 2>/dev/null || true
		local abspath
		abspath=$(realpath "$path" 2>/dev/null || readlink -f "$path" 2>/dev/null || echo "$path")
		local fcontext="${abspath}(/.*)?"
		run_cmd sudo semanage fcontext -a -t virt_image_t "$fcontext"
		run_cmd sudo restorecon -R -F "$path"

		# Fix ACL
		((verbose)) && echo "  Fixing ACLs..."
		rflag=""
		((is_dir)) && rflag="-R"
		run_cmd sudo setfacl $rflag -m u:qemu:rwx "$path"

		((verbose)) && echo "Fixed: $path"
	done
}

# To match pdf_utils style, no main block, meant for sourcing
# Usage: source the file, then qemu.permissions.fix /path
