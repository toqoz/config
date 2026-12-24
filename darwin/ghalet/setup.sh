# shellcheck shell=bash
# Create or start the ghalet Lima VM, register a GitHub App through
# ghalet's setup wizard on first run, keep the runner tool cache in the
# runner home, and start the runner service. Steps that are already
# done are skipped, so the script can be rerun.
set -euo pipefail

usage() {
  cat <<'EOF'
usage: ghalet-vm-setup [--name NAME] [--scope SCOPE --scale-set NAME [--runner-group GROUP]] [--autostart]

Run it from the Mac whose browser approves the GitHub App, with the
wizard's callback port forwarded:

  ssh -t -L 8765:127.0.0.1:8765 agent@forge01 ghalet-vm-setup --scope ORG --scale-set NAME --runner-group GROUP

  --name NAME          Lima instance name (default: ghalet)
  --scope SCOPE        GitHub organization or OWNER/REPO to register with
  --scale-set NAME     Scale set name and runs-on label
  --runner-group NAME  Existing organization runner group (default: the default group)
  --autostart          Start the VM when the macOS user logs in

--scope and --scale-set are required until the guest has
/etc/ghalet/config.yaml; after that, the configuration decides the targets.
EOF
}

limactl=${GHALET_LIMACTL:-/opt/homebrew/bin/limactl}
template=${GHALET_LIMA_TEMPLATE:-/etc/ghalet/lima.yaml}
name=ghalet
scope=
scale_set=
runner_group=
autostart=false
config=/etc/ghalet/config.yaml
tool_cache=/var/lib/ghalet-runner/toolcache
hook_source=${GHALET_JOB_STARTED_HOOK:-/etc/ghalet/job-started.sh}
hook=/usr/local/libexec/ghalet/job-started.sh
completed_source=${GHALET_JOB_COMPLETED_HOOK:-/etc/ghalet/job-completed.sh}
completed_hook=/usr/local/libexec/ghalet/job-completed.sh
short_tmp_base=/var/lib/ghalet-runner/tmp

# Set runner.env.RUNNER_TOOL_CACHE unless the configuration already sets
# it. Ghalet removes each job's work directory, which holds the default
# tool cache, so setup-node and setup-go would download again per job.
# Writes in place to keep ghalet's ownership and mode; prints "changed".
set_runner_env='
import sys, yaml
path, key, value = sys.argv[1:4]
with open(path) as f:
    config = yaml.safe_load(f) or {}
runner = config.get("runner") or {}
env = runner.get("env") or {}
if key in env:
    if key == "ACTIONS_RUNNER_HOOK_JOB_STARTED" and env[key] != value:
        sys.exit("ghalet-vm-setup: an existing job-started hook must be integrated explicitly")
    if key == "ACTIONS_RUNNER_HOOK_JOB_COMPLETED" and env[key] != value:
        sys.exit("ghalet-vm-setup: an existing job-completed hook must be integrated explicitly")
    sys.exit(0)
env[key] = value
runner["env"] = env
config["runner"] = runner
with open(path, "r+") as f:
    f.seek(0)
    f.truncate()
    yaml.safe_dump(config, f, sort_keys=False)
print("changed")
'

while [ $# -gt 0 ]; do
  case "$1" in
    --name) name=${2:?--name needs a value}; shift 2 ;;
    --scope) scope=${2:?--scope needs a value}; shift 2 ;;
    --scale-set) scale_set=${2:?--scale-set needs a value}; shift 2 ;;
    --runner-group) runner_group=${2:?--runner-group needs a value}; shift 2 ;;
    --autostart) autostart=true; shift ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done

step() { printf '==> %s\n' "$*" >&2; }
guest() { "$limactl" shell --workdir=/ "$name" "$@"; }

step "validating $template"
"$limactl" validate "$template"

status=$("$limactl" list --format '{{.Name}} {{.Status}}' | awk -v n="$name" '$1 == n { print $2 }')
case "$status" in
  "")
    step "creating VM $name"
    "$limactl" start --tty=false --name="$name" "$template"
    ;;
  Running) step "VM $name is running" ;;
  *)
    step "starting VM $name"
    "$limactl" start --tty=false "$name"
    ;;
esac

if guest sudo test -e "$config"; then
  step "$config exists in $name; skipping GitHub App setup"
else
  if [ -z "$scope" ] || [ -z "$scale_set" ]; then
    echo "ghalet-vm-setup: $name has no $config yet; pass --scope and --scale-set" >&2
    exit 2
  fi
  setup=(--scope "$scope" --scale-set "$scale_set" --listen 127.0.0.1:8765)
  if [ -n "$runner_group" ]; then
    setup+=(--runner-group "$runner_group")
  fi
  step "registering a GitHub App for $scope (open the printed URL in your browser)"
  guest sudo ghalet systemd app setup "${setup[@]}"
fi

# Jobs must not run as the ghalet service user.
if ! guest sudo grep -Eq '^[[:space:]]+user:[[:space:]]*ghalet-runner[[:space:]]*$' "$config"; then
  echo "ghalet-vm-setup: set runner.user to ghalet-runner in $config in $name" >&2
  exit 1
fi

changed=$(guest sudo python3 -c "$set_runner_env" "$config" RUNNER_TOOL_CACHE "$tool_cache")
hook_changed=$(guest sudo python3 -c "$set_runner_env" "$config" ACTIONS_RUNNER_HOOK_JOB_STARTED "$hook")
if [ -n "$hook_changed" ]; then changed=changed; fi
completed_hook_changed=$(guest sudo python3 -c "$set_runner_env" "$config" ACTIONS_RUNNER_HOOK_JOB_COMPLETED "$completed_hook")
if [ -n "$completed_hook_changed" ]; then changed=changed; fi
step "installing the per-job temporary-directory hooks"
guest sudo install -d -o ghalet-runner -g ghalet-runner -m 0700 "$short_tmp_base"
guest sudo install -D -o root -g root -m 0755 /dev/stdin "$hook" < "$hook_source"
guest sudo install -D -o root -g root -m 0755 /dev/stdin "$completed_hook" < "$completed_source"
guest sudo -u ghalet-runner test -r "$hook"
guest sudo -u ghalet-runner test -x "$hook"
guest sudo -u ghalet-runner test -r "$completed_hook"
guest sudo -u ghalet-runner test -x "$completed_hook"

step "starting the ghalet service"
guest sudo ghalet config validate --config "$config"
if [ -n "$changed" ] && guest systemctl is-active --quiet ghalet; then
  step "applying runner environment to the running service"
  guest sudo systemctl reload ghalet
fi
guest sudo systemctl enable --now ghalet
guest sudo ghalet status --fail-on-error --config "$config"

if [ "$autostart" = true ]; then
  step "enabling autostart for $name"
  "$limactl" autostart enable "$name"
fi

step "done; run a trusted workflow on this runner to check a job"
