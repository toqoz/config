# gh behind home/git-identities, which has chosen the account by pointing
# GH_CONFIG_DIR at its context.
#
# The gateway holds the tokens. This puts the account's placeholder where gh
# expects a token, and the gateway swaps it for the real one. Until this machine
# joins the gateway, gh runs unchanged.
set -euo pipefail

real_gh=@gh@
contexts=$HOME/.config/nix-contexts
state=$HOME/.local/state/github-gateway

context=${GH_CONFIG_DIR-}
context=${context%/gh}
if ! [ -e "$state/gitconfig" ] || [ "${context%/*}" != "$contexts" ] || [ -n "${GH_TOKEN-}" ]; then
  exec "$real_gh" "$@"
fi

# Contexts can share an account, so accounts are the distinct users in context
# order, and the gateway holds one credential for each.
account_of() {
  local dir user number n users=()
  shopt -s nocasematch
  for dir in "$contexts"/[0-9]*/; do
    dir=${dir%/}
    if ! [ -r "$dir/user" ]; then
      # Skipping it would renumber the accounts after it.
      echo "gh: $dir is incomplete, so the accounts cannot be told apart" >&2
      return 1
    fi
    user=$(<"$dir/user")
    number=${#users[@]}
    for ((n = 0; n < ${#users[@]}; n++)); do
      if [[ "${users[n]}" == "$user" ]]; then number=$n; fi
    done
    users[number]=$user
    if [ "$dir" = "$1" ]; then
      printf '%s\n' "$number"
      return 0
    fi
  done
  return 1
}

case "${1-} ${2-} ${3-}" in
  'auth git-credential get')
    account=$(account_of "$context")
    printf 'username=x-access-token\npassword=PH_github_%s\n' "$account"
    exit 0
    ;;
  'auth status '*) ;;
  # Logging in and out is about the local token, which the gateway replaces.
  'auth '*) exec "$real_gh" "$@" ;;
esac

account=$(account_of "$context")
export GH_TOKEN=PH_github_$account
export HTTPS_PROXY=http://127.0.0.1:@port@
# Go reads this outside macOS; on macOS the gateway's CA is in the System keychain.
export SSL_CERT_FILE=$state/ca-bundle.crt
unset GITHUB_TOKEN https_proxy
exec "$real_gh" "$@"
