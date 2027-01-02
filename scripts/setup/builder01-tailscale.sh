#!/bin/bash
# Join builder01 to the tailnet with tag:builder and Tailscale SSH.
set -euo pipefail

sudo tailscale up --ssh --operator=steward --advertise-tags=tag:builder
