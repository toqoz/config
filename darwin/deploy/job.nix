# Names shared by the launchd job on the target Mac (./default.nix) and the
# `deploy-<host>` flake app that starts it (flake.nix).
#
# The account allowed to start the job is per host and lives in
# `my.nixDeploy.user`; it is not a job-wide constant.
rec {
  label = "net.toqoz.nix-deploy";
  repo = "toqoz/config";
  branch = "main";
  log = "/var/log/nix-deploy.log";
  revision = "/var/db/${label}.revision";
  app = "/Library/PrivilegedHelperTools/${label}.app";
  launcher = "${app}/Contents/MacOS/${label}";
}
