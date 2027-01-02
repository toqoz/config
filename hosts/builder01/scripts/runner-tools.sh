#!/bin/bash
# Install the Rust toolchain for builder01's runner account, like forge01's VM.
set -euo pipefail

step() { printf '==> %s\n' "$*" >&2; }

runner=runner
runner_home=/Users/$runner
rustup_version=1.29.4
rustup_sha256=217d1f3386b158fa54c14e234bf59b060abfb955d511e2603e94ace0467796f8

installed=
if sudo -u "$runner" test -x "$runner_home/.cargo/bin/rustup"; then
  installed=$(sudo -u "$runner" env HOME="$runner_home" \
    "$runner_home/.cargo/bin/rustup" --version 2>/dev/null | awk 'NR == 1 { print $2 }' || true)
fi
if [ "$installed" = "$rustup_version" ]; then
  step "rustup $rustup_version already installed"
else
  step "installing rustup $rustup_version for $runner"
  # Not in the steward's per-user temp directory, which runner cannot enter.
  work=$(mktemp -d /tmp/builder01-rustup.XXXXXX)
  trap 'rm -rf "$work"' EXIT
  chmod 0755 "$work"
  curl --fail --location --retry 3 -o "$work/rustup-init" \
    "https://static.rust-lang.org/rustup/archive/$rustup_version/aarch64-apple-darwin/rustup-init"
  echo "$rustup_sha256  $work/rustup-init" | shasum -a 256 -c -
  chmod 0755 "$work/rustup-init"
  sudo -u "$runner" env HOME="$runner_home" \
    CARGO_HOME="$runner_home/.cargo" RUSTUP_HOME="$runner_home/.rustup" \
    "$work/rustup-init" -y --no-modify-path --profile default --default-toolchain stable
  rm -rf "$work"
  trap - EXIT
fi

step "linking rustup proxies in /usr/local/bin"
sudo install -d -m 0755 /usr/local/bin
tools=$(sudo -u "$runner" sh -c 'for tool in "$HOME"/.cargo/bin/*; do printf "%s\n" "$tool"; done')
while IFS= read -r tool; do
  [ -n "$tool" ] || continue
  sudo ln -sfn "$tool" "/usr/local/bin/$(basename "$tool")"
done <<<"$tools"
sudo -u "$runner" test -x /usr/local/bin/cargo
