# dsh-token — save the DSH sign-in token to 1Password and blank it in the log.
#
# DSH makes a new token each time it starts and prints it once, in the URL that
# signs a browser in. The service's log is the only place to find it.
#
# The log is changed only after the saved item has been read back. Tokens go
# through pipes, never through arguments, which other processes can see.

host=@host@
log=@log@
vault='@vault@'
title='@title@'

if [ "$#" -ne 0 ]; then
  echo "usage: dsh-token" >&2
  exit 64
fi

die() {
  printf 'dsh-token: %s\n' "$*" >&2
  exit 1
}

# Runs a command where the log is.
if [ -e "$log" ]; then
  where="this machine"
  on_host() { bash -c "$1"; }
else
  where=$host
  # The command expands on this side on purpose.
  # shellcheck disable=SC2029
  on_host() { ssh -o ConnectTimeout=10 "$host" "$1"; }
fi

# The `op` function of the interactive shell, run as a script: it signs in with
# the service account from the Keychain, which the plain command would not use.
op() { zsh -f @op@ "$@"; }

sign_in_urls() {
  on_host "grep -aoE 'https?://[^/[:space:]]+/[?]token=[A-Za-z0-9_-]+' $log || true" </dev/null
}

# Overwrites each token given on stdin with as many asterisks. DSH keeps the log
# open and appends to it, so the file must keep its inode, and its length too:
# rewriting it could lose a line that DSH prints meanwhile.
# shellcheck disable=SC2016
blank='
  use strict; use warnings;
  chomp(my @tokens = <STDIN>);
  open(my $log, "+<:raw", $ARGV[0]) or die "$ARGV[0]: $!\n";
  my $text = do { local $/; <$log> };
  for my $token (grep { length } @tokens) {
    my $at = -1;
    while (($at = index($text, $token, $at + 1)) >= 0) {
      seek($log, $at, 0) or die "$ARGV[0]: $!\n";
      print $log "*" x length($token);
    }
  }
  close($log) or die "$ARGV[0]: $!\n";
'

urls=$(sign_in_urls)
[ -n "$urls" ] || die "no token in $log on $where; it has been saved already, or DSH has not finished starting"
url=${urls##*$'\n'}

id=$(op item list --vault "$vault" --format json | @jq@ -r --arg title "$title" '
  map(select(.title == $title))
  | if length > 1 then error("more than one item is called \($title)") else .[0].id // empty end')

# shellcheck disable=SC2016
fill='
  ($url | sub(".*token="; "")) as $token
  | .fields |= map(
      if .id == "password" then .value = $token
      elif .label == "sign-in URL" then .value = $url
      else . end)'

if [ -n "$id" ]; then
  op item get "$id" --vault "$vault" --reveal --format json |
    @jq@ --rawfile url <(printf '%s' "$url") "$fill" |
    op item edit "$id" --vault "$vault" >/dev/null
else
  id=$(@jq@ -n --arg title "$title" --rawfile url <(printf '%s' "$url") '{
      title: $title,
      category: "LOGIN",
      fields: [
        { id: "password", type: "CONCEALED", purpose: "PASSWORD", label: "password" },
        { id: "sign_in_url", type: "CONCEALED", label: "sign-in URL" }
      ]
    } | '"$fill" |
    op item create --vault "$vault" --url "${url%%[?]*}" --format json - |
    @jq@ -r .id)
fi

op item get "$id" --vault "$vault" --reveal --format json |
  @jq@ -e --rawfile url <(printf '%s' "$url") '
    [.fields[] | select(.id == "password" or .label == "sign-in URL").value]
    | sort == ([$url, ($url | sub(".*token="; ""))] | sort)' >/dev/null ||
  die "1Password did not keep the token in \"$title\"; the log is unchanged"
echo "Saved to 1Password: $title in $vault"

# Another look at the log decides whether this worked, not the exit status:
# Tailscale SSH can report success for a command that failed.
printf '%s\n' "$urls" | sed 's/.*token=//' | sort -u | on_host "/usr/bin/perl -e '$blank' $log" || true
left=$(sign_in_urls)
if [ -n "$left" ]; then
  [ "${left##*$'\n'}" = "$url" ] && die "could not blank the token in $log on $where"
  die "DSH restarted meanwhile and printed a new token; run dsh-token again"
fi
echo "Blanked in the log on $where"
