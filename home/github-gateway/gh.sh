# gh, sent through the GitHub gateway on harbor01.
#
# The gateway holds the tokens. This wrapper decides which account a command is
# for and puts that account's placeholder in GH_TOKEN; the gateway swaps it for
# the real token. Until this machine joins the gateway, gh runs unchanged.
#
# The account comes from the repository the command names, then from the remotes
# of the current directory. GITHUB_GATEWAY_IDENTITY (an organization, a user, or
# a context number) overrides both.
set -euo pipefail

real_gh=@gh@
real_git=@git@
proxy=http://127.0.0.1:@port@
contexts=$HOME/.config/nix-contexts
state=$HOME/.local/state/github-gateway

[ -e "$state/gitconfig" ] || exec "$real_gh" "$@"

# Print the number of the account for $1: an organization, a user, or the number
# of a context. Contexts can share an account, so accounts are the distinct users
# in context order, and the gateway holds one credential for each.
# Always called in a command substitution, which keeps shopt to itself.
account_for() {
  local want=$1 dir user number n by_user='' users=()
  shopt -s nocasematch
  for dir in "$contexts"/[0-9]*/; do
    dir=${dir%/}
    [ -d "$dir" ] || continue
    if ! [ -r "$dir/org" ] || ! [ -r "$dir/user" ]; then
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
    if [[ "${dir##*/}" == "$want" || "$(<"$dir/org")" == "$want" ]]; then
      printf '%s\n' "$number"
      return 0
    fi
    if [[ -z "$by_user" && "$user" == "$want" ]]; then by_user=$number; fi
  done
  [ -n "$by_user" ] || return 1
  printf '%s\n' "$by_user"
}

# Print the owner in a repository argument: [HOST/]OWNER/REPO or a github.com URL.
owner_of() {
  local value=$1
  case "$value" in
    *[[:space:]]*) return 1 ;;
    *github.com[:/]*) value=${value#*github.com[:/]} ;;
    *://*) return 1 ;;
  esac
  value=${value#/}
  case "$value" in
    */*) printf '%s\n' "${value%%/*}" ;;
    *) return 1 ;;
  esac
}

# Git passes the repository path because gitconfig sets useHttpPath, so git gets
# the account of the repository it is talking to, wherever it runs.
if [ "${1-} ${2-}" = "auth git-credential" ]; then
  [ "${3-}" = get ] || exit 0
  request=$(cat)
  host='' path=''
  while IFS='=' read -r key value; do
    case "$key" in
      host) host=$value ;;
      path) path=$value ;;
    esac
  done <<<"$request"
  if [ "$host" = github.com ] && [ -n "$path" ] && account=$(account_for "${path%%/*}"); then
    printf 'username=x-access-token\npassword=PH_github_%s\n' "$account"
    exit 0
  fi
  exec "$real_gh" "$@" <<<"$request"
fi

# A caller that brings its own token, or a gh started by this wrapper.
[ -z "${GH_TOKEN-}" ] || exec "$real_gh" "$@"

case "${1-} ${2-}" in
  ' ' | -* | help\ * | version\ * | completion\ * | config\ * | alias\ *) exec "$real_gh" "$@" ;;
  auth\ status) ;;
  auth\ *) exec "$real_gh" "$@" ;;
esac

# Candidates in the order the command states them. Values that are free text
# are skipped, so a link in a comment body never picks the account.
owners=()
add_owner() { owners+=("$1"); }
add_repo() {
  local owner
  if owner=$(owner_of "$1"); then add_owner "$owner"; fi
}
args=("$@")
for ((i = 1; i < $#; i++)); do
  arg=${args[i]}
  next=${args[i + 1]-}
  case "$arg" in
    --help) exec "$real_gh" "$@" ;;
    --) break ;;
    -R | --repo) add_repo "$next"; i=$((i + 1)) ;;
    --repo=*) add_repo "${arg#*=}" ;;
    -R?*) add_repo "${arg#-R}" ;;
    --owner | --org) add_owner "$next"; i=$((i + 1)) ;;
    --owner=* | --org=*) add_owner "${arg#*=}" ;;
    -f | -F | --field | --raw-field)
      # gh api graphql -f owner=... names an owner. Elsewhere -f takes no value.
      if [ "$1" = api ]; then
        case "$next" in
          owner=* | org=* | login=*) add_owner "${next#*=}" ;;
        esac
        i=$((i + 1))
      fi
      ;;
    -b | --body | -t | --title | -n | --notes | --description | --homepage | --template)
      i=$((i + 1))
      ;;
    -*) ;;
    *://github.com/*) add_repo "$arg" ;;
    repos/*/* | /repos/*/*) [ "$1" != api ] || add_repo "${arg#*repos/}" ;;
    orgs/* | /orgs/*)
      if [ "$1" = api ]; then
        arg=${arg#*orgs/}
        add_owner "${arg%%[/?]*}"
      fi
      ;;
    */*) [ "$1" != repo ] || add_repo "$arg" ;;
    *) if [ "$1 ${2-}" = "repo list" ] && [ "$i" -ge 2 ]; then add_owner "$arg"; fi ;;
  esac
done
[ -z "${GH_REPO-}" ] || add_repo "$GH_REPO"

account=
if [ -n "${GITHUB_GATEWAY_IDENTITY-}" ]; then
  account=$(account_for "$GITHUB_GATEWAY_IDENTITY") || {
    echo "gh: GITHUB_GATEWAY_IDENTITY=$GITHUB_GATEWAY_IDENTITY matches no context in $contexts" >&2
    exit 1
  }
else
  # origin first: in a fork it is the side this machine's account owns.
  while read -r _ url; do
    add_repo "$url"
  done < <(
    "$real_git" config --get-regexp '^remote\.origin\.url$' 2>/dev/null || true
    "$real_git" config --get-regexp '^remote\..*\.url$' 2>/dev/null || true
  )
  for owner in ${owners[@]+"${owners[@]}"}; do
    if account=$(account_for "$owner"); then break; fi
  done
fi

if [ -z "$account" ]; then
  echo "gh: no account for this command, so it runs without a token. Name a repository with -R, or set GITHUB_GATEWAY_IDENTITY." >&2
  exec "$real_gh" "$@"
fi

export GH_TOKEN=PH_github_$account
export HTTPS_PROXY=$proxy
# Go reads this outside macOS; on macOS the gateway's CA is in the System keychain.
export SSL_CERT_FILE=$state/ca-bundle.crt
unset GITHUB_TOKEN https_proxy
exec "$real_gh" "$@"
