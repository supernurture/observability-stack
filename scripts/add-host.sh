#!/usr/bin/env bash
# Gives a host its own ingest credentials: writes server/proxy/users/<host>.caddy and prints the
# password for that host's agent/.env. Revoke by deleting the file; either way, reload Caddy.
set -euo pipefail

host=${1:?usage: scripts/add-host.sh <host-name> [users-dir]}
dir=${2:-$(dirname "$0")/../server/proxy/users}
[[ $host =~ ^[a-z0-9][a-z0-9.-]*$ ]] || { echo "host name: lowercase letters, digits, dots, dashes" >&2; exit 1; }
[ -e "$dir/$host.caddy" ] && { echo "$dir/$host.caddy exists; delete it first to rotate" >&2; exit 1; }

password=$(head -c 24 /dev/urandom | base64 | tr -d '/+=')
caddy=$("$(dirname "$0")/image.sh" caddy "$(dirname "$0")/../server/compose.yaml")
hash=$(docker run --rm "$caddy" caddy hash-password --plaintext "$password" | tr -d '\n' | base64 -w0)
mkdir -p "$dir"
echo "$host $hash" > "$dir/$host.caddy"

echo "Wrote $dir/$host.caddy. Reload Caddy:"
echo "  docker compose -f server/compose.yaml exec caddy caddy reload --config /etc/caddy/Caddyfile"
echo "In $host's agent/.env:"
echo "  HOST_NAME=$host"
echo "  INGEST_PASSWORD=$password"
