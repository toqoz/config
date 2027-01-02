#!/usr/bin/env bash
# Copy the otel-lgtm data directory from forge01 to harbor01.
#
# Run this on remilis after applying the configuration that removes the stack
# from forge01 and adds it to harbor01. It stops both containers, copies the
# data through a staging directory, fixes ownership for the rootful Podman
# container, and starts harbor01's service again.
set -euo pipefail

forge=${FORGE_HOST:-agent@forge01}
harbor=${HARBOR_HOST:-nixos@harbor01}
source=${SOURCE_DATA:-/Users/agent/.local/share/quota-dashboard/data/}

staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT

# Stop the old container on forge01 so Prometheus and Grafana flush and no new
# writes land in the directory while it is copied. Removing it also keeps the
# container's restart policy from bringing it back.
ssh "$forge" 'DOCKER_HOST=${DOCKER_HOST:-unix:///Users/agent/.colima/default/docker.sock} docker rm -f quota-otel-lgtm' 2>/dev/null || true

# Stop harbor01's container before replacing its data directory.
ssh -t "$harbor" 'sudo systemctl stop podman-otel-lgtm.service'

rsync -a --delete "$forge:$source" "$staging/"
ssh "$harbor" 'rm -rf /tmp/otel-lgtm-migration && mkdir -p /tmp/otel-lgtm-migration'
rsync -a --delete "$staging/" "$harbor:/tmp/otel-lgtm-migration/"
ssh -t "$harbor" '
  sudo install -d -m 0700 -o root -g root /var/lib/otel-lgtm/data &&
  sudo rsync -a --delete /tmp/otel-lgtm-migration/ /var/lib/otel-lgtm/data/ &&
  sudo chown -R root:root /var/lib/otel-lgtm/data &&
  rm -rf /tmp/otel-lgtm-migration &&
  sudo systemctl start podman-otel-lgtm.service
'
