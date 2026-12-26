# Names shared by the launchd job on the target Mac (./default.nix) and the
# `deploy-<host>` flake app that starts it from another Mac (flake.nix).
rec {
  label = "net.toqoz.nix-deploy";
  log = "/var/log/nix-deploy.log";
  launcher = "/Library/PrivilegedHelperTools/${label}";
}
