#!/usr/bin/env bash
# Prints the image a compose file pins for a repository, e.g. image.sh grafana/loki server/compose.yaml,
# so scripts and the Makefile run what compose runs. Fails if the file does not pin it.
set -euo pipefail
repo=${1:?usage: scripts/image.sh <repository> <compose file>}
file=${2:?usage: scripts/image.sh <repository> <compose file>}
image=$(sed -nE "s#^[[:space:]]*image:[[:space:]]*(${repo//./\\.}[:@][^[:space:]]+).*#\1#p" "$file" | head -1)
[ -n "$image" ] || { echo "no image for $repo in $file" >&2; exit 1; }
echo "$image"
