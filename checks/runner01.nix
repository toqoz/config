# What keeps jobs on runner01 away from the rest of the machine and its secrets.
# Jobs run as `runner` and execute whatever their dependencies contain.
{ pkgs, lib, runner }:
let
  jobs = "runner";
  home = runner.home-manager.users.${jobs};
  agent = home.launchd.agents.ghalet;
  sudoRules = lib.filter (lib.hasInfix "NOPASSWD")
    (lib.splitString "\n" runner.security.sudo.extraConfig);
  template = builtins.readFile ../darwin/ghalet-macos/config.yaml;
in
# The primary user is tailscaled's operator and may use sudo.
assert lib.assertMsg (runner.system.primaryUser != jobs)
  "runner01: jobs must not run as the primary user";
assert lib.assertMsg
  (runner.my.nixDeploy.user != jobs
    && lib.all (lib.hasPrefix "${runner.my.nixDeploy.user} ") sudoRules)
  "runner01: only the deploy account may have a passwordless sudo rule";
assert lib.assertMsg (runner.sops.secrets == { } && runner.sops.templates == { })
  "runner01: secrets must not be deployed to a machine that runs jobs";
assert lib.assertMsg (!runner.homebrew.enable)
  "runner01: a switch must not upgrade or remove tools that jobs use";
assert lib.assertMsg
  (agent.enable && agent.domain == "gui" && lib.attrNames runner.home-manager.users == [ "admin" jobs ])
  "runner01: ghalet must run in the login session of ${jobs}";
# launchd kills ghalet at this limit, so it must outlast the 10-minute drain.
assert lib.assertMsg (agent.config.ExitTimeOut > 600)
  "runner01: ghalet needs time to finish running jobs";
assert lib.assertMsg
  (lib.hasInfix "RUNNER_TOOL_CACHE: ${home.home.homeDirectory}/hostedtoolcache\n" template)
  "runner01: the tool cache must be where actions/setup-python expects it";
pkgs.runCommand "runner01-check" { } "touch $out"
