# Prepare one identity for git and gh from its decrypted fields.
#
# git picks an identity by the owner in a repository's remotes, and gh does the
# same in home/git-identities/gh.sh, so nothing depends on the shell or on where
# a repository was cloned. Owner names are secret, which is why these files are
# written here and not by Nix.
set -eu
umask 077

context=$1
base=$2
hosts_source=$3
config_source=$4
# sops creates $context as root; the caller hands these two to the user.
for directory in gh git; do
  [ -d "$context/$directory" ] || { echo "Missing $context/$directory" >&2; exit 1; }
done
org=$(cat "$context/org")
user=$(cat "$context/user")
for value in "$org" "$user"; do
  case "$value" in
    ''|*[!a-zA-Z0-9-]*|-*|*-) echo 'Invalid GitHub organization or user' >&2; exit 1 ;;
  esac
done
for field in author_name author_email; do
  value=$(cat "$context/$field")
  case "$value" in
    ''|*'
'*) echo 'Invalid Git author value' >&2; exit 1 ;;
  esac
done

# Replace $1 with standard input in one step.
install_file() {
  local tmp
  tmp=$(mktemp "$1.XXXXXX")
  cat >"$tmp"
  mv -f "$tmp" "$1"
}

# gh updates these after `gh auth login`, so only the first run writes them.
for name in hosts config; do
  case "$name" in
    hosts) source=$hosts_source ;;
    config) source=$config_source ;;
  esac
  destination="$context/gh/$name.yml"
  if [ ! -e "$destination" ] || [ -L "$destination" ]; then
    install_file "$destination" <"$source"
  fi
done

quoted() {
  local value
  value=$(cat "$context/$1")
  value=${value//\\/\\\\}
  printf '"%s"' "${value//\"/\\\"}"
}
{
  echo '[user]'
  printf '\tname = %s\n' "$(quoted author_name)"
  printf '\temail = %s\n' "$(quoted author_email)"
} | install_file "$context/git/identity"

# GitHub ignores the case of an owner, and git's URL patterns do not.
pattern=
for ((i = 0; i < ${#org}; i++)); do
  char=${org:i:1}
  case "$char" in
    [a-zA-Z]) pattern+="[${char^}${char,}]" ;;
    *) pattern+=$char ;;
  esac
done
for url in "https://github.com/" "https://*@github.com/" "git@github.com:" "ssh://git@github.com/"; do
  printf '[includeIf "hasconfig:remote.*.url:%s%s/**"]\n\tpath = identity\n' "$url" "$pattern"
done | install_file "$context/git/by-remote"

# For a repository that has no remote yet.
printf '[includeIf "gitdir/i:%s/%s/"]\n\tpath = identity\n' "$base" "$org" |
  install_file "$context/git/by-directory"

# Remove what the direnv-based setup left. Anything else with these names is not
# ours.
for name in .gh:gh .envrc:envrc; do
  link=$base/$org/${name%%:*}
  if [ -L "$link" ] && [ "$(readlink "$link")" = "$context/${name#*:}" ]; then rm "$link"; fi
done
