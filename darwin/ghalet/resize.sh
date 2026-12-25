# shellcheck shell=bash
# Change a set-up ghalet Lima VM's CPUs, memory, disk, or jobs run at once.
# Values that are not given stay as they are; with none, print them.
set -euo pipefail

usage() {
  cat <<'EOF'
usage: ghalet-vm-resize [--name NAME] [--cpus N] [--memory GIB] [--disk GIB] [--max-runners N]

Run it from remilis:

  ssh agent@forge01 ghalet-vm-resize --max-runners 6

  --name NAME       Lima instance name (default: ghalet)
  --cpus N          VM CPUs
  --memory GIB      VM memory in GiB
  --disk GIB        VM disk in GiB (can only grow)
  --max-runners N   Jobs run at once: capacity.maxRunners and each
                    target's scaling.maxRunners in /etc/ghalet/config.yaml

Without --cpus, --memory, --disk or --max-runners, print the current
values. A new limit reloads a running service, which waits for assigned
jobs. A new size restarts the VM; a running ghalet first stops, which
also waits for assigned jobs. The guest expands its root filesystem to
a larger disk on the next boot.
EOF
}

limactl=${GHALET_LIMACTL:-/opt/homebrew/bin/limactl}
name=ghalet
cpus=
memory=
disk=
max_runners=
config=/etc/ghalet/config.yaml
gib=$((1024 * 1024 * 1024))

# With "show", print capacity.maxRunners and each target's
# scaling.maxRunners. With a number, set them all to it; ghalet defaults
# both to 2, and a target cannot use more than its own limit. Writes in
# place to keep ghalet's ownership and mode; prints "changed".
max_runners_py='
import sys, yaml
path, value = sys.argv[1:3]
with open(path) as f:
    config = yaml.safe_load(f) or {}
targets = config.get("targets") or []
if value == "show":
    def show(label, section):
        limit, note = (section or {}).get("maxRunners"), ""
        if limit is None:
            limit, note = 2, " (ghalet default)"
        print(label + ": " + str(limit) + note)
    show("max runners", config.get("capacity"))
    for target in targets:
        show("max runners for " + str(target.get("scaleSet")), target.get("scaling"))
    sys.exit(0)
before = yaml.safe_dump(config, sort_keys=False)
def limit(section):
    section = section or {}
    section["maxRunners"] = int(value)
    return section
config["capacity"] = limit(config.get("capacity"))
for target in targets:
    target["scaling"] = limit(target.get("scaling"))
if yaml.safe_dump(config, sort_keys=False) == before:
    sys.exit(0)
with open(path, "r+") as f:
    f.seek(0)
    f.truncate()
    yaml.safe_dump(config, f, sort_keys=False)
print("changed")
'

while [ $# -gt 0 ]; do
  case "$1" in
    --name) name=${2:?--name needs a value}; shift 2 ;;
    --cpus) cpus=${2:?--cpus needs a value}; shift 2 ;;
    --memory) memory=${2:?--memory needs a value}; shift 2 ;;
    --disk) disk=${2:?--disk needs a value}; shift 2 ;;
    --max-runners) max_runners=${2:?--max-runners needs a value}; shift 2 ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done
for value in "$cpus" "$memory" "$disk" "$max_runners"; do
  if [ -n "$value" ] && ! [[ "$value" =~ ^[1-9][0-9]*$ ]]; then
    echo "ghalet-vm-resize: --cpus, --memory, --disk and --max-runners take a positive integer" >&2
    exit 2
  fi
done

step() { printf '==> %s\n' "$*" >&2; }
guest() { "$limactl" shell --workdir=/ "$name" "$@"; }
# An enabled service starts with the VM; wait until it has read its
# configuration so a later change is applied by reload.
wait_service() {
  if guest systemctl is-enabled --quiet ghalet; then
    guest sudo systemctl start ghalet
  fi
}

read -r status current_cpus current_memory current_disk < <(
  "$limactl" list --format '{{.Name}} {{.Status}} {{.CPUs}} {{.Memory}} {{.Disk}}' |
    awk -v n="$name" '$1 == n { print $2, $3, $4, $5 }'
) || true
if [ -z "$status" ]; then
  echo "ghalet-vm-resize: no VM named $name; run ghalet-vm-setup first" >&2
  exit 1
fi

if [ -z "$cpus$memory$disk$max_runners" ]; then
  echo "VM $name: $status, $current_cpus CPUs, $(awk -v b="$current_memory" -v g="$gib" 'BEGIN { print b / g }')GiB memory, $(awk -v b="$current_disk" -v g="$gib" 'BEGIN { print b / g }')GiB disk"
  if [ "$status" = Running ] && guest sudo test -e "$config"; then
    guest sudo python3 -c "$max_runners_py" "$config" show
  fi
  exit 0
fi

edit=()
if [ -n "$cpus" ] && [ "$cpus" != "$current_cpus" ]; then
  edit+=(--cpus "$cpus")
fi
if [ -n "$memory" ] && [ "$((memory * gib))" != "$current_memory" ]; then
  edit+=(--memory "$memory")
fi
if [ -n "$disk" ] && [ "$((disk * gib))" != "$current_disk" ]; then
  if [ "$((disk * gib))" -lt "$current_disk" ]; then
    echo "ghalet-vm-resize: $name already has a $(awk -v b="$current_disk" -v g="$gib" 'BEGIN { print b / g }')GiB disk; it can only grow" >&2
    exit 1
  fi
  edit+=(--disk "$disk")
fi
resize() {
  step "resizing VM $name: ${edit[*]}"
  "$limactl" edit --tty=false --start=false "${edit[@]}" "$name"
  step "starting VM $name"
  "$limactl" start --tty=false "$name"
  wait_service
}

# The guest configuration can only change while the VM runs. A stopped VM
# is resized as it starts; a running one restarts after the change.
if [ "$status" != Running ]; then
  if [ ${#edit[@]} -gt 0 ]; then
    resize
    edit=()
  else
    step "starting VM $name"
    "$limactl" start --tty=false "$name"
    wait_service
  fi
fi

if ! guest sudo test -e "$config"; then
  echo "ghalet-vm-resize: $name has no $config; run ghalet-vm-setup first" >&2
  exit 1
fi
changed=
if [ -n "$max_runners" ]; then
  changed=$(guest sudo python3 -c "$max_runners_py" "$config" "$max_runners")
  guest sudo ghalet config validate --config "$config"
fi

if [ ${#edit[@]} -gt 0 ]; then
  step "stopping ghalet in $name to resize the VM (waits for assigned jobs)"
  guest sudo systemctl stop ghalet
  result=$(guest systemctl show ghalet -p Result --value)
  if [ "$result" != success ]; then
    echo "ghalet-vm-resize: ghalet stopped with Result=$result; check its journal before resizing $name" >&2
    exit 1
  fi
  "$limactl" stop "$name"
  resize
elif [ -n "$changed" ] && guest systemctl is-active --quiet ghalet; then
  step "applying max runners $max_runners to the running service (waits for assigned jobs)"
  guest sudo systemctl reload ghalet
fi

if guest systemctl is-active --quiet ghalet; then
  guest sudo ghalet status --fail-on-error --config "$config"
fi
step "done"
