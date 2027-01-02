# tailnet

Declarative management of the tailnet with `taildef`. The policy and tailnet
settings live here as templates so personal emails and the tailnet domain name
stay in `secrets.sops.json`.

## Files

- `policy.hujson.in` — Tailscale ACL policy, with placeholders for private values.
- `tailnet.yaml.in` — tailnet settings, DNS, contacts, and services.
- `secrets.sops.json` — sops-encrypted values for the placeholders.

`render.py` substitutes the secrets into a temporary directory; `taildef`
never reads the templates directly. `scripts/tailnet.sh` reads the Tailscale API
key from 1Password (`op read`) when a command needs it.

## Commands

From the repository root:

```sh
nix run .#tailnet-validate -- -remote
nix run .#tailnet-plan
nix run .#tailnet-apply -- -yes
```

`tailnet-validate` without `-remote` works locally without the API key. The
plan, apply, and remote validate commands use the key from 1Password. The age
key that decrypts `secrets.sops.json` is on remilis.

## Editing

Edit the `.in` files for policy or settings changes. Edit the decrypted secrets
file and re-encrypt it when a private value changes:

```sh
sops tailnet/secrets.sops.json
```

`taildef import` writes plaintext `tailnet.yaml` and `policy.hujson`. Move any
new private values into `secrets.sops.json` and the placeholders into the
templates before committing.
