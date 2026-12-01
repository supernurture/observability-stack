#!/usr/bin/env bash
# A fixed-size filesystem per data store, so one that fills up stops alone instead of filling the server's
# disk: an ext4 image file, loop-mounted at boot through /etc/fstab. Run as root on the stack's server.
set -euo pipefail

usage() {
	cat >&2 <<'EOF'
usage: scripts/data-volume.sh create <loki|tempo|prometheus> <size>    e.g. create loki 20G
       scripts/data-volume.sh grow   <loki|tempo|prometheus> <new-size> online, no restart
       scripts/data-volume.sh status
DATA_ROOT (default /var/lib/observability) holds images/<name>.img and the mount <name>/.
EOF
	exit 1
}

root=${DATA_ROOT:-/var/lib/observability}
cmd=${1:-}
name=${2:-}
size=${3:-}

owner() { # the user each image runs as, which must own its data directory
	case $1 in
	loki | tempo) echo 10001:10001 ;;
	prometheus) echo 65534:65534 ;;
	*) usage ;;
	esac
}

[ "$cmd" = status ] && { df -h --output=target,size,used,avail,pcent "$root"/*/ 2>/dev/null || true; exit 0; }
[ -n "$name" ] && [ -n "$size" ] || usage
[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
image=$root/images/$name.img
mountpoint=$root/$name
chown_to=$(owner "$name")

case $cmd in
create)
	[ -e "$image" ] && { echo "$image exists; use grow" >&2; exit 1; }
	mkdir -p "$root/images" "$mountpoint"
	fallocate -l "$size" "$image"
	mkfs.ext4 -q -F -m 0 -L "obs-$name" "$image" # -m 0: no blocks reserved for root, the store gets them all
	grep -q " $mountpoint " /etc/fstab || echo "$image $mountpoint ext4 loop,noatime,nofail 0 2" >>/etc/fstab
	mount "$mountpoint"
	chown "$chown_to" "$mountpoint"
	echo "Mounted $(df -h --output=size "$mountpoint" | tail -1 | tr -d ' ') at $mountpoint. In server/.env:"
	echo "  $(echo "$name" | tr a-z A-Z)_DATA=$mountpoint"
	;;
grow)
	device=$(findmnt -n -o SOURCE "$mountpoint") || { echo "$mountpoint is not mounted" >&2; exit 1; }
	fallocate -l "$size" "$image" # only ever extends: fallocate does not shrink a file
	losetup -c "$device"
	resize2fs "$device" >/dev/null 2>&1 || { resize2fs "$device"; exit 1; } # quiet unless it fails
	echo "$mountpoint is now $(df -h --output=size "$mountpoint" | tail -1 | tr -d ' ')"
	;;
*) usage ;;
esac
