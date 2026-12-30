# Opt-in entry point for the forge01 subscription credentials.
set -euo pipefail
state=$HOME/.local/state/github-gateway
if [[ ! -s "$HOME/.config/clawpatrol/wg.conf" || ! -s "$state/ca-bundle.crt" ]]; then
  echo "gateway-agent: join the harbor01 gateway and start the tunnel first" >&2
  exit 1
fi

export HTTPS_PROXY=http://127.0.0.1:3781
export https_proxy=$HTTPS_PROXY
export NO_PROXY=localhost,127.0.0.1,::1
export no_proxy=$NO_PROXY
export SSL_CERT_FILE="$state/ca-bundle.crt"
export NODE_EXTRA_CA_CERTS="$HOME/.clawpatrol/ca.crt"

case ${1-} in
  claude)
    shift
    unset ANTHROPIC_API_KEY CLAUDE_CODE_OAUTH_TOKEN
    unset CLAUDE_CODE_USE_BEDROCK CLAUDE_CODE_USE_VERTEX CLAUDE_CODE_USE_FOUNDRY
    export ANTHROPIC_BASE_URL=https://api.anthropic.com
    export ANTHROPIC_AUTH_TOKEN=PH_claude_subscription
    exec @claude@ "$@"
    ;;
  codex)
    shift
    export HARBOR01_CODEX_TOKEN=PH_codex_subscription
    exec @codex@ \
      -c 'model_provider="harbor01"' \
      -c 'model_providers.harbor01={name="harbor01",base_url="https://chatgpt.com/backend-api/codex",env_key="HARBOR01_CODEX_TOKEN",wire_api="responses"}' "$@"
    ;;
  *)
    echo "usage: gateway-agent {codex|claude} [args...]" >&2
    exit 2
    ;;
esac
