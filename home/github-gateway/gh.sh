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

[ -e "$state/gitconfig" ] || exec "$real_gh" "$@"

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

# Write a gh configuration that is logged in to every account with its
# placeholder, and that names the socket leading to the gateway.
write_logins() {
  local dir number count=0
  umask 077
  mkdir -p "$state/gh"
  {
    printf 'github.com:\n    users:\n'
    for dir in "$contexts"/[0-9]*/; do
      dir=${dir%/}
      number=$(account_of "$dir")
      [ "$number" -eq "$count" ] || continue
      printf '        %s:\n            oauth_token: PH_github_%s\n' "$(<"$dir/user")" "$number"
      count=$((count + 1))
    done
    printf '    user: %s\n    oauth_token: PH_github_0\n' "$(<"$contexts/0/user")"
  } >"$state/gh/hosts.yml.$$"
  printf 'version: "1"\nhttp_unix_socket: %s\n' "$state/api.sock" >"$state/gh/config.yml.$$"
  mv -f "$state/gh/hosts.yml.$$" "$state/gh/hosts.yml"
  mv -f "$state/gh/config.yml.$$" "$state/gh/config.yml"
}

# T3 Code asks gh for its logins, outside of any repository, and then calls
# GitHub itself.
if [ -z "${GH_CONFIG_DIR-}${GH_TOKEN-}" ] && [ -d "$contexts/0" ]; then
  case "${1-} ${2-}" in
    'auth token' | 'auth status' | 'config get')
      write_logins
      export GH_CONFIG_DIR=$state/gh
      exec "$real_gh" "$@"
      ;;
  esac
fi

context=${GH_CONFIG_DIR-}
context=${context%/gh}
if [ "${context%/*}" != "$contexts" ] || [ -n "${GH_TOKEN-}" ]; then
  exec "$real_gh" "$@"
fi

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
