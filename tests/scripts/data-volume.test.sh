#!/usr/bin/env bash
# Runs scripts/data-volume.sh as on a server, inside a privileged container with its own /etc/fstab:
# create, ownership, fstab, grow online, and a remount from fstab as after a reboot.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
docker run --rm --privileged -v "$ROOT/scripts:/scripts:ro" debian:13-slim bash -c '
set -euo pipefail
fail() { echo "  FAIL $*"; exit 1; }
pass() { echo "  PASS $*"; }
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq >/dev/null 2>&1 && apt-get install -y -qq e2fsprogs >/dev/null 2>&1
export DATA_ROOT=/srv/obs
# The kernel is the host'"'"'s: free only this loop device. A loop mount autoclears it on umount;
# losetup -D would detach every loop device on the machine.
trap "umount $DATA_ROOT/loki 2>/dev/null || true" EXIT

/scripts/data-volume.sh create loki 64M >/tmp/out
size=$(df -m --output=size $DATA_ROOT/loki | tail -1 | tr -d " ")
[ "$size" -ge 55 ] && [ "$size" -le 64 ] && pass "create: a ${size}M filesystem for 64M" || fail "create: size ${size}M"
[ "$(stat -c %u:%g $DATA_ROOT/loki)" = 10001:10001 ] && pass "owned by Loki user 10001" || fail "owner $(stat -c %u:%g $DATA_ROOT/loki)"
grep -q "LOKI_DATA=$DATA_ROOT/loki" /tmp/out && pass "prints the server/.env line" || fail "output: $(cat /tmp/out)"
grep -q "$DATA_ROOT/images/loki.img $DATA_ROOT/loki ext4 loop" /etc/fstab && pass "in /etc/fstab" || fail "fstab"
/scripts/data-volume.sh create loki 64M 2>/dev/null && fail "create twice succeeded" || pass "refuses to create twice"

dd if=/dev/zero of=$DATA_ROOT/loki/fill bs=1M count=200 2>/dev/null && fail "wrote past the cap" || pass "a write past the cap fails: ENOSPC"
rm $DATA_ROOT/loki/fill
echo keep > $DATA_ROOT/loki/keep
/scripts/data-volume.sh grow loki 128M >/dev/null
size=$(df -m --output=size $DATA_ROOT/loki | tail -1 | tr -d " ")
[ "$size" -ge 115 ] && pass "grow: ${size}M, online, data kept: $(cat $DATA_ROOT/loki/keep)" || fail "grow: ${size}M"

umount $DATA_ROOT/loki && mount $DATA_ROOT/loki
[ "$(cat $DATA_ROOT/loki/keep)" = keep ] && pass "remounts from fstab, as after a reboot" || fail "remount"
/scripts/data-volume.sh create grafana 1M 2>/dev/null && fail "accepted an unknown store" || pass "refuses an unknown store"
'
