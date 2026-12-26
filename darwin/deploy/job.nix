# Names shared by the launchd job on the target Mac (./default.nix) and the
# `deploy-<host>` flake app that starts it from another Mac (flake.nix).
rec {
  label = "net.toqoz.nix-deploy";
  # The only account that may start the job. It is created by hand (README.md)
  # because nix-darwin creates users without setting a password.
  user = "deploy";
  repo = "toqoz/config";
  branch = "main";
  log = "/var/log/nix-deploy.log";
  revision = "/var/db/${label}.revision";
  launcher = "/Library/PrivilegedHelperTools/${label}";
}
