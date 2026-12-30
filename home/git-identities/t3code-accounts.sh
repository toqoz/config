# Tell T3 Code which GitHub account reads each organization's repositories.
#
# T3 Code asks gh for a login by name instead of naming the repository, so gh.sh
# cannot choose for it. Its settings hold the same choice. A running server picks
# up the change.
#
# shellcheck disable=SC2016 # The $names in single quotes belong to jq.
set -euo pipefail

jq=@jq@
contexts=$HOME/.config/nix-contexts
settings=$HOME/.t3/userdata/settings.json

owners='{}'
for dir in "$contexts"/[0-9]*/; do
  [ -r "${dir}org" ] && [ -r "${dir}user" ] || continue
  owners=$("$jq" --arg org "$(<"${dir}org")" --arg user "$(<"${dir}user")" \
    '. + { ($org | ascii_downcase): $user }' <<<"$owners")
done
[ "$owners" != '{}' ] || exit 0

current='{}'
if [ -s "$settings" ]; then current=$(<"$settings"); fi
if ! merged=$("$jq" --argjson owners "$owners" \
  '.sourceControlHosts.github.hosts["github.com"].owners += $owners' <<<"$current"); then
  echo "t3code: $settings is not valid, so its GitHub accounts were left alone" >&2
  exit 0
fi
# T3 Code writes this file too, so leave it alone when nothing would change.
if [ "$merged" = "$current" ]; then exit 0; fi

umask 077
mkdir -p "${settings%/*}"
printf '%s\n' "$merged" >"$settings.$$"
mv -f "$settings.$$" "$settings"
