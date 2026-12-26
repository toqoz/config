# Keep a WireGuard tunnel to the GitHub gateway open and offer it to gh and git
# as an HTTP proxy on loopback.
#
# clawpatrol join writes wg.conf and the gateway's CA. This derives everything
# else from them on each start; gitconfig is the marker that gh.sh, git.sh, and
# ~/.config/git/config follow, so removing the join turns the gateway off.
set -euo pipefail
umask 077

wg_conf=$HOME/.config/clawpatrol/wg.conf
ca=$HOME/.clawpatrol/ca.crt
state=${XDG_STATE_HOME:-$HOME/.local/state}/github-gateway

mkdir -p "$state"
if [ ! -s "$wg_conf" ] || [ ! -s "$ca" ]; then
  rm -f "$state/gitconfig"
  exit 0
fi

# The tunnel runs inside Tailscale, whose interface carries 1280-byte packets.
# wireproxy resolves names through the tunnel; the gateway answers every DNS
# query it sees with its own resolver, so the server named here is not contacted.
{
  awk '
    tolower($0) ~ /^[[:space:]]*(mtu|dns)[[:space:]]*=/ { next }
    { print }
    tolower($0) ~ /^[[:space:]]*\[interface\]/ { print "MTU = 1200\nDNS = 1.1.1.1" }
  ' "$wg_conf"
  printf '\n[http]\nBindAddress = 127.0.0.1:%s\n' '@port@'
} >"$state/wireproxy.conf"

# git trusts exactly one file, so keep the public roots next to the gateway's CA.
cat @cacert@ "$ca" >"$state/ca-bundle.crt"

cat >"$state/gitconfig.new" <<CONFIG
[http "https://github.com/"]
	proxy = http://127.0.0.1:@port@
	sslCAInfo = $state/ca-bundle.crt
[credential "https://github.com"]
	useHttpPath = true
CONFIG
mv -f "$state/gitconfig.new" "$state/gitconfig"

exec @wireproxy@ --silent --config "$state/wireproxy.conf"
