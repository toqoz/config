# What keeps jobs on builder01 away from the rest of the machine and its secrets.
# Jobs run as `runner` and execute whatever their dependencies contain.
{ pkgs, lib, runner }:
let
  controller = "controller";
  jobs = "runner";
  agent = runner.home-manager.users.${controller}.launchd.agents.ghalet;
  sudoRules = lib.filter (lib.hasInfix "NOPASSWD")
    (lib.splitString "\n" runner.security.sudo.extraConfig);
  toJobs = lib.hasPrefix "${controller} ALL=(${jobs}:staff) NOPASSWD: /nix/store/";
  template = lib.splitString "\n" (builtins.readFile ../darwin/ghalet-macos/config.yaml);
in
# The primary user is tailscaled's operator and may use sudo.
assert lib.assertMsg (!(lib.elem runner.system.primaryUser [ controller jobs ]))
  "builder01: neither ghalet nor jobs may run as the primary user";
# ghalet's App key belongs to the controller.
assert lib.assertMsg (lib.elem "  user: ${jobs}" template)
  "builder01: jobs must not run as ghalet's own account";
assert lib.assertMsg
  (runner.my.nixDeploy.user == "deploy"
    && lib.all (rule: lib.hasPrefix "deploy " rule || toJobs rule) sudoRules
    && lib.any toJobs sudoRules)
  "builder01: the only passwordless sudo rules are the deploy job and ghalet's step down to ${jobs}";
assert lib.assertMsg (runner.sops.secrets == { } && runner.sops.templates == { })
  "builder01: secrets must not be deployed to a machine that runs jobs";
assert lib.assertMsg (!runner.homebrew.enable)
  "builder01: a switch must not upgrade or remove tools that jobs use";
assert lib.assertMsg (runner.services.openssh.enable == false)
  "builder01: macOS Remote Login must stay off; use Screen Sharing and Tailscale SSH";
assert lib.assertMsg
  (agent.enable && agent.domain == "gui" && lib.attrNames runner.home-manager.users == [ controller "steward" ])
  "builder01: ghalet must run in the login session of ${controller}";
# launchd kills ghalet at this limit, so it must outlast the 10-minute drain.
assert lib.assertMsg (agent.config.ExitTimeOut > 600)
  "builder01: ghalet needs time to finish running jobs";
assert lib.assertMsg (lib.elem "    RUNNER_TOOL_CACHE: /Users/${jobs}/hostedtoolcache" template)
  "builder01: the tool cache must be where ruby/setup-ruby expects it";
pkgs.runCommand "builder01-check" { } "touch $out"
