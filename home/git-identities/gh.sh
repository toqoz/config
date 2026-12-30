# gh, run as the account that belongs to the repository.
#
# Each identity in ~/.config/nix-contexts has its own gh configuration. The
# account comes from the repository the command names, then from the remotes of
# the current directory, then from the directory itself. GITHUB_IDENTITY (an
# organization, a user, or an identity number) overrides all of them.
set -euo pipefail

real_gh=@gh@
real_git=@git@
contexts=$HOME/.config/nix-contexts

# T3 Code hands its agents the login it chose for their checkout, which is a
# placeholder where the gateway holds the tokens (home/github-gateway). Agents
# also work on other repositories, so choose for each command as usual.
case "${GH_TOKEN-}" in
  PH_github_*) unset GH_TOKEN ;;
esac

# The caller has chosen already: a script with its own token or configuration, or
# a gh that this wrapper started.
if [ -n "${GH_TOKEN-}${GITHUB_TOKEN-}${GH_CONFIG_DIR-}" ] || ! [ -d "$contexts/0" ]; then
  exec "$real_gh" "$@"
fi

# Print the identity for $1: an organization, or else a user, or a number.
# Always called in a command substitution, which keeps shopt to itself.
identity_for() {
  local want=$1 dir id by_user=''
  shopt -s nocasematch
  for dir in "$contexts"/[0-9]*/; do
    dir=${dir%/}
    id=${dir##*/}
    [ -r "$dir/org" ] && [ -r "$dir/user" ] || continue
    if [[ "$id" == "$want" || "$(<"$dir/org")" == "$want" ]]; then
      printf '%s\n' "$id"
      return 0
    fi
    if [[ -z "$by_user" && "$(<"$dir/user")" == "$want" ]]; then by_user=$id; fi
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

run_as() {
  export GH_CONFIG_DIR=$contexts/$1/gh
  shift
  exec "$real_gh" "$@"
}

if [ -n "${GITHUB_IDENTITY-}" ]; then
  id=$(identity_for "$GITHUB_IDENTITY") || {
    echo "gh: GITHUB_IDENTITY=$GITHUB_IDENTITY matches no identity in $contexts" >&2
    exit 1
  }
  run_as "$id" "$@"
fi

# Git passes the repository path because useHttpPath is set, so git gets the
# account of the repository it is talking to, wherever it runs.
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
  if [ "$host" = github.com ] && [ -n "$path" ] && id=$(identity_for "${path%%/*}"); then
    run_as "$id" "$@" <<<"$request"
  fi
  exec "$real_gh" "$@" <<<"$request"
fi

case "${1-} ${2-}" in
  ' ' | -* | help\ * | version\ * | completion\ *) exec "$real_gh" "$@" ;;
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

# origin first: in a fork it is the side this machine's account owns.
while read -r _ url; do
  add_repo "$url"
done < <(
  "$real_git" config --get-regexp '^remote\.origin\.url$' 2>/dev/null || true
  "$real_git" config --get-regexp '^remote\..*\.url$' 2>/dev/null || true
)
# A repository without a remote, or the directory it will be cloned into.
directory=$(pwd -P)/
case "$directory" in
  "$HOME"/src/github.com/?*/*)
    directory=${directory#"$HOME"/src/github.com/}
    add_owner "${directory%%/*}"
    ;;
esac
for owner in ${owners[@]+"${owners[@]}"}; do
  if id=$(identity_for "$owner"); then run_as "$id" "$@"; fi
done

case "${1-} ${2-}" in
  'auth token' | 'auth status' | 'config get') ;;
  *) echo "gh: no account for this command, so it runs without one. Name a repository with -R, or set GITHUB_IDENTITY." >&2 ;;
esac
exec "$real_gh" "$@"
