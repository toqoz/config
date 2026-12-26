# git for a machine that sends github.com through the gateway on ras01.
#
# Claw Patrol 0.5.16 recognizes a Git request by the .git in its path and sends
# every other one with a Bearer token, which github.com refuses for Git. Remotes
# often lack the suffix (ghq clones without it), so add it for this invocation.
# Drop this file once Claw Patrol accepts both forms.
set -euo pipefail

real_git=@git@
state=${XDG_STATE_HOME:-$HOME/.local/state}/github-gateway

[ -e "$state/gitconfig" ] || exec "$real_git" "$@"

args=("$@")
globals=()
i=0
while [ "$i" -lt "$#" ]; do
  case "${args[i]}" in
    -C | -c | --git-dir | --work-tree | --namespace | --config-env)
      globals+=("${args[i]}" "${args[i + 1]-}")
      i=$((i + 2))
      ;;
    -*)
      globals+=("${args[i]}")
      i=$((i + 1))
      ;;
    *) break ;;
  esac
done

case "${args[i]-}" in
  clone | fetch | pull | push | ls-remote | remote | submodule | lfs) ;;
  *) exec "$real_git" "$@" ;;
esac

count=${GIT_CONFIG_COUNT:-0}
add_config() {
  export "GIT_CONFIG_KEY_$count=$1" "GIT_CONFIG_VALUE_$count=$2"
  count=$((count + 1))
}

# insteadOf matches prefixes and the longest one wins. Every URL therefore gets a
# rule for its .git form as well, or app would also rewrite app.git and app2.git.
seen=' '
while IFS= read -r url; do
  url=${url%/}
  [[ "$url" =~ ^https://github\.com/[A-Za-z0-9-]+/[A-Za-z0-9._-]+$ ]] || continue
  url=${url%.git}
  case "$seen" in *" $url "*) continue ;; esac
  seen+="$url "
  add_config "url.$url.git.insteadOf" "$url"
  add_config "url.$url.git.insteadOf" "$url.git"
done < <(
  printf '%s\n' "${args[@]:i}"
  for source in '' --blob=HEAD:.gitmodules; do
    "$real_git" ${globals[@]+"${globals[@]}"} config ${source:+"$source"} \
      --get-regexp '^(remote|submodule)\..*\.(push)?url$' 2>/dev/null |
      while read -r _ url; do printf '%s\n' "$url"; done || true
  done
)
export GIT_CONFIG_COUNT=$count

exec "$real_git" "$@"
