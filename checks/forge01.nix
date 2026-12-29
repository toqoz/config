{ pkgs, lib, llm-agents, forge, remilis }:
let
  forgeHome = forge.home-manager.users.agent;
  remilisHome = remilis.home-manager.users.toqoz;
  paths = packages: map (package: package.outPath) packages;
  toolPaths = home: builtins.filter
    (path: path != home.home.sessionVariablesPackage.outPath)
    (paths home.home.packages);
  # deepseek-harness and t3code are the permitted home.packages divergences:
  # both are forge01-only by design, asserted present there and absent on
  # remilis below. The T3 Code desktop bundle on remilis comes from the same
  # pinned llm-agents revision as the CLI.
  byPname = pname: builtins.filter (package: (package.pname or "") == pname);
  forgePnpm = byPname "pnpm" forgeHome.home.packages;
  forgeDeepseek = byPname "deepseek-harness" forgeHome.home.packages;
  remilisDeepseek = byPname "deepseek-harness" remilisHome.home.packages;
  deepseekAgent = forgeHome.launchd.agents.deepseek-harness;
  deepseekPrepare = forgeHome.home.activation.deepseekHarnessDataDir;
  deepseekData = "${forgeHome.xdg.dataHome}/deepseek-harness";
  codexAgent = forgeHome.launchd.agents.codex-app-server;
  codexPrepare = forgeHome.home.activation.prepareCodexAppServer;
  codexState = "${forgeHome.xdg.stateHome}/codex-app-server";
  forgeT3Code = byPname "t3code" forgeHome.home.packages;
  remilisT3Code = byPname "t3code" remilisHome.home.packages;
  t3codeAgent = forgeHome.launchd.agents.t3code;
  remilisT3codeAgent = remilisHome.launchd.agents.t3code;
  t3codePrepare = forgeHome.home.activation.prepareT3CodeLogs;
  t3codeState = "${forgeHome.xdg.stateHome}/t3code";
  # forge01 sends gh and git through the GitHub gateway, so it alone has the
  # gateway client and its own builds of the two commands.
  gatewayPackages = byPname "clawpatrol" forgeHome.home.packages
    ++ [ forgeHome.programs.gh.package forgeHome.programs.git.package ];
  gatewayInclude = "\n[include]\n\tpath = \"${forgeHome.xdg.stateHome}/github-gateway/gitconfig\"\n";
  # The git wrapper without the line that names the git it runs.
  gitWrapper = home: builtins.filter
    (line: !(lib.hasInfix "real_git=/nix/store/" line))
    (lib.splitString "\n" home.programs.git.package.text);
  extraHome = lib.subtractLists
    (toolPaths remilisHome ++ paths forgeDeepseek ++ paths forgePnpm ++ paths forgeT3Code
      ++ paths gatewayPackages)
    (toolPaths forgeHome);
  # forge01 runs the ghalet runner VM, so the ghalet VM commands are the
  # permitted environment.systemPackages divergences.
  byName = name: builtins.filter (package: (package.name or "") == name);
  extraSystem = lib.subtractLists
    (paths remilis.environment.systemPackages
      ++ paths (byName "ghalet-vm-setup" forge.environment.systemPackages)
      ++ paths (byName "ghalet-vm-resize" forge.environment.systemPackages))
    (paths forge.environment.systemPackages);
  normalize = home: lib.replaceStrings [ home.home.homeDirectory ] [ "$HOME" ];
  sameText = path:
    normalize forgeHome forgeHome.home.file.${path}.text
    == normalize remilisHome remilisHome.home.file.${path}.text;
  sameVariable = name:
    normalize forgeHome forgeHome.home.sessionVariables.${name}
    == normalize remilisHome remilisHome.home.sessionVariables.${name};
  shellFiles = [ ".zshenv" ".config/zsh/.zshenv" ".config/zsh/.zprofile" ".config/zsh/.zshrc" ];
  # Home Manager embeds the host's session-vars store path. remilis alone
  # adds Neovim's vimdiff alias to the shared rc.
  normalizeShell = home: text: normalize home (lib.replaceStrings
    [ home.home.sessionVariablesPackage.outPath ] [ "$SESSION_VARS" ] text);
  remilisShellExtras = [
    "alias -- vimdiff='nvim -d'\n"
  ];
  sameShell = path:
    normalizeShell forgeHome forgeHome.home.file.${path}.text
    == normalizeShell remilisHome (lib.replaceStrings remilisShellExtras [ "" ] remilisHome.home.file.${path}.text);
  zshrc = forgeHome.home.file.".config/zsh/.zshrc".text;
  zprofile = forgeHome.home.file.".config/zsh/.zprofile".text;
  repoLink = home: source: target:
    toString source == toString (home.lib.file.mkOutOfStoreSymlink "${home.my.repoPath}/${target}");
  deployJob = import ../darwin/deploy/job.nix;
  deployDaemon = config: config.launchd.daemons.nix-deploy.serviceConfig;
  deployPlist = config: config.environment.launchDaemons."${deployJob.label}.plist".text;
  launchctlRules = config:
    builtins.filter (lib.hasInfix "launchctl") (lib.splitString "\n" config.security.sudo.extraConfig);
  forgeDeploy = forge.my.nixDeploy;
  remilisDeploy = remilis.my.nixDeploy;
  forgeSkills = forgeHome.programs.agent-skills;
  remilisSkills = remilisHome.programs.agent-skills;
in
assert lib.assertMsg (
  forge.networking.hostName == "forge01"
  && forge.networking.localHostName == "forge01"
  && forge.networking.computerName == "forge01"
) "forge01 must set all macOS host names to forge01";
assert lib.assertMsg (
  forge.system.primaryUser == "agent"
  && builtins.attrNames forge.home-manager.users == [ "agent" ]
  && forge.users.users.agent.home == "/Users/agent"
  && forgeHome.home.username == "agent"
  && forgeHome.home.homeDirectory == "/Users/agent"
) "forge01 must manage the agent account at /Users/agent";
assert lib.assertMsg (
  lib.all (host:
    let
      user = host.system.primaryUser;
      home = host.users.users.${user}.home;
    in
    host.sops.age.keyFile == "${home}/.config/sops/age/keys.txt"
    && host.sops.secrets."git-identity-0-org".owner == user
    && host.sops.secrets."git-identity-0-org".path == "${home}/.config/nix-contexts/0/org"
    && host.sops.secrets."ssh-dev-hostname".owner == user
    && host.sops.templates.ssh-config.path == "${home}/.config/nix-contexts/ssh/config"
    && lib.hasInfix "Include ~/.config/nix-contexts/ssh/config" host.home-manager.users.${user}.home.file.".ssh/config".text
  ) [ forge remilis ]
) "Git and SSH secrets must use each host's primary user and home";
assert lib.assertMsg (extraHome == [ ])
  "forge01 home.packages contains packages absent from remilis: ${lib.concatStringsSep ", " extraHome}";
assert lib.assertMsg (builtins.length forgeDeepseek == 1)
  "forge01 must install exactly one deepseek-harness package";
assert lib.assertMsg (
  remilisDeepseek == [ ]
  && !(remilisHome.home.activation ? deepseekHarnessDataDir)
  && !(remilisHome.launchd.agents ? deepseek-harness)
  && !(remilisHome.launchd.agents ? ds-bot-api-serve)
) "remilis must not install or run deepseek-harness";
assert lib.assertMsg (
  lib.elem "writeBoundary" deepseekPrepare.after
  && lib.elem "linkGeneration" deepseekPrepare.after
  && lib.elem "setupLaunchAgents" deepseekPrepare.before
  && forgeHome.home.activation ? setupLaunchAgents
  && lib.hasInfix "run mkdir -p" deepseekPrepare.data
  && lib.hasInfix "run chmod 700" deepseekPrepare.data
  && lib.hasInfix "run touch" deepseekPrepare.data
  && lib.hasInfix "run chmod 600" deepseekPrepare.data
  && lib.hasInfix "umask 077" deepseekPrepare.data
  && !(lib.hasInfix "deepseek-harness-install" deepseekPrepare.data)
) "forge01 must prepare deepseek-harness directories privately after user configuration and before launchd setup";
assert lib.assertMsg (
  deepseekAgent.enable
  && deepseekAgent.domain == "gui"
  && deepseekAgent.config.LimitLoadToSessionType == null
  && deepseekAgent.config.ProgramArguments == [ "${(builtins.head forgeDeepseek).outPath}/bin/deepseek-harness-service" ]
  && deepseekAgent.config.WorkingDirectory == forgeHome.home.homeDirectory
  && lib.all (path: lib.elem path (lib.splitString ":" deepseekAgent.config.EnvironmentVariables.PATH))
    (forgeHome.home.sessionPath ++ [ "${forgeHome.home.profileDirectory}/bin" "/run/current-system/sw/bin" "/usr/bin" "/bin" ])
  && deepseekAgent.config.EnvironmentVariables.DSH_NODE == forgeHome.home.sessionVariables.DSH_NODE
  && deepseekAgent.config.RunAtLoad
  && deepseekAgent.config.KeepAlive == true
  && deepseekAgent.config.ThrottleInterval == 10
  && deepseekAgent.config.Umask == 63
  && deepseekAgent.config.StandardOutPath == "${deepseekData}/log/stdout.log"
  && deepseekAgent.config.StandardErrorPath == "${deepseekData}/log/stderr.log"
) "forge01 must automatically start and restart the pinned service in HOME with private logs, from the gui domain so the login keychain is available";
assert lib.assertMsg (
  !(remilisHome.home.activation ? prepareCodexAppServer)
  && !(remilisHome.launchd.agents ? codex-app-server)
  && lib.elem "linkGeneration" codexPrepare.after
  && lib.elem "mergeCodexConfig" codexPrepare.after
  && lib.elem "setupLaunchAgents" codexPrepare.before
) "Codex app-server must be forge01-only and prepare state after Codex config but before launchd setup";
assert lib.assertMsg (
  codexAgent.enable
  && codexAgent.domain == "user"
  && builtins.length codexAgent.config.ProgramArguments == 1
  && lib.hasPrefix "/nix/store/" (builtins.head codexAgent.config.ProgramArguments)
  && lib.hasSuffix "-codex-app-server" (builtins.head codexAgent.config.ProgramArguments)
  && codexAgent.config.WorkingDirectory == forgeHome.home.homeDirectory
  && codexAgent.config.EnvironmentVariables.HOME == forgeHome.home.homeDirectory
  && codexAgent.config.EnvironmentVariables.PATH == deepseekAgent.config.EnvironmentVariables.PATH
  && codexAgent.config.RunAtLoad
  && codexAgent.config.KeepAlive == true
  && codexAgent.config.ThrottleInterval == 10
  && codexAgent.config.Umask == 63
  && codexAgent.config.StandardOutPath == "${codexState}/log/stdout.log"
  && codexAgent.config.StandardErrorPath == "${codexState}/log/stderr.log"
) "forge01 must run the store-pinned Codex app-server in HOME with private logs and automatic restart";
assert lib.assertMsg (
  builtins.length forgeT3Code == 1
  && builtins.length remilisT3Code == 1
  && (builtins.head forgeT3Code).outPath == (builtins.head remilisT3Code).outPath
) "both hosts must install the same pinned T3 Code CLI";
assert lib.assertMsg (
  remilisHome.home.file ? "Applications/T3 Code (Beta).app"
  && !(forgeHome.home.file ? "Applications/T3 Code (Beta).app")
  && !(lib.elem "t3-code" (map (cask: cask.name) remilis.homebrew.casks))
) "remilis must link the T3 Code desktop bundle from nix instead of installing the cask";
assert lib.assertMsg (
  !(forgeHome.home.activation ? mergeT3CodeDesktopSettings)
  && remilisHome.home.activation ? mergeT3CodeDesktopSettings
  && lib.hasInfix "localEnvironmentEnabled: false"
    remilisHome.home.activation.mergeT3CodeDesktopSettings.data
) "remilis must turn off the desktop app's local environment so it can use the service";
assert lib.assertMsg (
  remilisT3codeAgent.enable
  && remilisT3codeAgent.domain == "gui"
  && remilisT3codeAgent.config.ProgramArguments == [
    "${(builtins.head remilisT3Code).outPath}/bin/t3"
    "serve"
    "--no-browser"
    "--tailscale-serve"
    "--tailscale-serve-port"
    "3373"
  ]
  && remilisT3codeAgent.config.EnvironmentVariables.T3CODE_HOST == "127.0.0.1"
  && remilisT3codeAgent.config.EnvironmentVariables.T3CODE_PORT == "3773"
  && lib.elem "/usr/local/bin"
    (lib.splitString ":" remilisT3codeAgent.config.EnvironmentVariables.PATH)
  && remilisHome.home.activation ? prepareT3CodeLogs
) "remilis must run the same T3 Code server as forge01, with its own tailnet port";
assert lib.assertMsg (
  t3codeAgent.enable
  && t3codeAgent.domain == "gui"
  && t3codeAgent.config.ProgramArguments == [
    "${(builtins.head forgeT3Code).outPath}/bin/t3"
    "serve"
    "--no-browser"
    "--tailscale-serve"
    "--tailscale-serve-port"
    "3773"
  ]
  && lib.elem "/usr/local/bin"
    (lib.splitString ":" t3codeAgent.config.EnvironmentVariables.PATH)
  && t3codeAgent.config.WorkingDirectory == forgeHome.home.homeDirectory
  && t3codeAgent.config.EnvironmentVariables.T3CODE_HOST == "127.0.0.1"
  && t3codeAgent.config.EnvironmentVariables.T3CODE_PORT == "3773"
  && t3codeAgent.config.RunAtLoad
  && t3codeAgent.config.KeepAlive == true
  && t3codeAgent.config.ThrottleInterval == 10
  && t3codeAgent.config.Umask == 63
  && t3codeAgent.config.StandardOutPath == "${t3codeState}/log/stdout.log"
  && t3codeAgent.config.StandardErrorPath == "${t3codeState}/log/stderr.log"
  && lib.elem "linkGeneration" t3codePrepare.after
  && lib.elem "setupLaunchAgents" t3codePrepare.before
) "forge01 must run the T3 Code server on loopback with private logs and automatic restart";
assert lib.assertMsg (extraSystem == [ ])
  "forge01 environment.systemPackages contains packages absent from remilis: ${lib.concatStringsSep ", " extraSystem}";
assert lib.assertMsg (
  lib.all (host:
    let casks = map (cask: cask.name) host.homebrew.casks;
    in lib.elem "chatgpt" casks && !(lib.elem "codex-app" casks)
  ) [ forge remilis ]
  && lib.all (home:
    lib.elem llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.codex.outPath
      (paths home.home.packages)
  ) [ forgeHome remilisHome ]
) "both hosts must share ChatGPT without Codex.app and retain the llm-agents Codex CLI";
assert lib.assertMsg (
  forge.programs._1password.enable
  && forge.programs._1password.package.outPath == remilis.programs._1password.package.outPath
) "forge01 must share 1Password desktop and CLI with remilis";
assert lib.assertMsg (
  lib.all (host:
    let
      system = host.system;
      home = host.home;
    in
    system.services.tailscale.enable
    && !(lib.elem "tailscale-app" (map (cask: cask.name) system.homebrew.casks))
    && home.my.tailscale.cli == lib.getExe system.services.tailscale.package
    && lib.hasInfix
      (builtins.unsafeDiscardStringContext
        "${lib.getExe system.services.tailscale.package} set --ssh --operator=${system.system.primaryUser}")
      system.system.activationScripts.postActivation.text
  ) [
    { system = forge; home = forgeHome; }
    { system = remilis; home = remilisHome; }
  ]
) "both hosts must run tailscaled instead of the Tailscale app and enable Tailscale SSH on switch";
assert lib.assertMsg (
  forgeHome.android-sdk.enable
  && forgeHome.android-sdk.finalPackage.outPath == remilisHome.android-sdk.finalPackage.outPath
  && normalize forgeHome forgeHome.android-sdk.path == normalize remilisHome remilisHome.android-sdk.path
  && lib.all sameVariable [ "ANDROID_HOME" "ANDROID_SDK_ROOT" "ANDROID_NDK_HOME" ]
) "forge01 must share the Android SDK, emulator, system image, and paths with remilis";
assert lib.assertMsg (
  forge.launchd.user.agents.orbstack-headless == remilis.launchd.user.agents.orbstack-headless
) "forge01 must share OrbStack headless startup with remilis";
assert lib.assertMsg (!forge.services.aerospace.enable && !forge.system.keyboard.enableKeyMapping)
  "forge01 must not enable Aerospace or keyboard remapping";
assert lib.assertMsg (
  forgeHome.programs.git.enable
  && forgeHome.programs.git.ignores == remilisHome.programs.git.ignores
  && forgeHome.xdg.configFile."git/ignore".source == remilisHome.xdg.configFile."git/ignore".source
  && gitWrapper forgeHome == gitWrapper remilisHome
  && lib.replaceStrings [ "${forgeHome.programs.gh.package}" ] [ "${remilisHome.programs.gh.package}" ]
    forgeHome.xdg.configFile."git/config".text
  == remilisHome.xdg.configFile."git/config".text + gatewayInclude
) "forge01 must use the same Git settings and wrapper as remilis, except for the GitHub gateway";
assert lib.assertMsg (
  !(remilisHome.launchd.agents ? github-gateway)
  && byPname "clawpatrol" remilisHome.home.packages == [ ]
) "only forge01 may send gh and git through the GitHub gateway";
assert lib.assertMsg (
  forgeSkills.enable
  && forgeSkills.catalog == remilisSkills.catalog
  && forgeSkills.targets == remilisSkills.targets
) "forge01 must deploy the same skill catalog and targets as remilis";
assert lib.assertMsg (
  lib.all (name:
    let
      render = skills: skills.skills.explicit.${name}.transform {
        original = "@VGW_HOST@";
        dependencies = { };
      };
    in render forgeSkills == "forge01" && render remilisSkills == "remilis"
  ) [ "vgw-publish" "vgw-handoff" ]
) "VersityGW skills must render each host's own IAM prefix";
assert lib.assertMsg (
  forgeHome.programs.zsh.enable
  && forge.programs.zsh.enable
  && forge.programs.zsh.enableCompletion
  && lib.hasInfix "autoload -U compinit && compinit" forge.environment.etc.zshrc.text
  && forgeHome.programs.zsh.dotDir == "${forgeHome.xdg.configHome}/zsh"
  && remilisHome.programs.zsh.dotDir == "${remilisHome.xdg.configHome}/zsh"
  && lib.all sameShell shellFiles
  && lib.hasInfix "source ${forgeHome.programs.zsh.dotDir}/.zshenv" forgeHome.home.file.".zshenv".text
  && builtins.length (lib.splitString "brew shellenv zsh" zprofile) == 2
  && !lib.hasInfix "brew shellenv zsh" forge.programs.zsh.interactiveShellInit
  && forgeHome.programs.fzf.enable
  && forgeHome.programs.fzf.enableZshIntegration
  && forgeHome.programs.starship.enable
  && forgeHome.programs.tmux.enable
  && lib.hasInfix (builtins.unsafeDiscardStringContext "${forgeHome.programs.fzf.package}/share/fzf/key-bindings.zsh") zshrc
  && lib.hasInfix (builtins.unsafeDiscardStringContext "${forgeHome.programs.starship.package}/bin/starship init zsh") zshrc
  && forgeHome.programs.direnv.enable
  && forgeHome.programs.direnv.enableZshIntegration
  && forgeHome.programs.direnv.nix-direnv.enable
  && lib.hasInfix
    (builtins.unsafeDiscardStringContext "${lib.getExe forgeHome.programs.direnv.package} hook zsh")
    zshrc
  && forgeHome.programs.codex.enable
) "forge01 must use the full shared zsh with one Homebrew init, fzf, starship, tmux, and direnv";
assert lib.assertMsg (
  lib.all sameVariable [ "ASDF_CONFIG_FILE" "ASDF_DATA_DIR" "XDG_CONFIG_HOME" "XDG_DATA_HOME" "Z_DATA_DIR" "Z_CACHE_DIR" "DISABLE_TELEMETRY" "STARSHIP_CONFIG" "WGETHSTS" ]
  && forgeHome.home.sessionVariables.XDG_CONFIG_HOME == forgeHome.xdg.configHome
  && normalize forgeHome forgeHome.my.repoPath == normalize remilisHome remilisHome.my.repoPath
  && map (normalize forgeHome) forgeHome.home.sessionPath == map (normalize remilisHome) remilisHome.home.sessionPath
  && forgeHome.home.file.".local/share/home-scripts/bin".source == remilisHome.home.file.".local/share/home-scripts/bin".source
  && lib.all (home:
    repoLink home home.xdg.configFile."asdf/.asdfrc".source "home/asdf/.asdfrc"
    && repoLink home home.home.file.".tool-versions".source "home/asdf/.tool-versions"
    && repoLink home home.xdg.configFile."zsh/functions".source "home/zsh/functions"
    && repoLink home home.xdg.configFile."starship.toml".source "home/starship/config.toml"
  ) [ forgeHome remilisHome ]
  && normalize forgeHome forgeHome.xdg.configFile."tmux/tmux.conf".text
    == normalize remilisHome remilisHome.xdg.configFile."tmux/tmux.conf".text
  && normalize forgeHome forgeHome.home.activation.installAsdfPlugins.data
    == normalize remilisHome remilisHome.home.activation.installAsdfPlugins.data
  && forgeHome.home.activation.installAsdfPlugins.after == remilisHome.home.activation.installAsdfPlugins.after
  && forgeHome.home.activation.installAsdfPlugins.before == remilisHome.home.activation.installAsdfPlugins.before
) "forge01 must share asdf, XDG paths, checkout links, and shell support configuration with remilis";
assert lib.assertMsg (
  forgeHome.home.activation.configurePi == remilisHome.home.activation.configurePi
  && forgeHome.home.file.".pi/agent/AGENTS.md".source == remilisHome.home.file.".pi/agent/AGENTS.md".source
  && lib.all (home:
    !(home.home.file ? ".pi/agent/pstack-models.md")
    && !(home.home.file ? ".agents/pstack-src")
    && !(home.programs.agent-skills.sources ? pstack)
    && !(home.programs.agent-skills.skills.explicit ? pstack-dsh)
  ) [ forgeHome remilisHome ]
  && sameText ".pi/agent/keybindings.json"
) "forge01 must share Pi configuration and package activation with remilis";
assert lib.assertMsg (
  sameText ".npmrc"
  && forgeHome.home.file.".npmrc".text == "registry=https://npm.flatt.tech/\n"
  && forgeHome.xdg.configFile."pnpm/config.yaml".text == remilisHome.xdg.configFile."pnpm/config.yaml".text
  && forgeHome.xdg.configFile."pnpm/config.yaml".text == ''
    registry: https://npm.flatt.tech/
    minimumReleaseAge: 4320
  ''
) "forge01 must use the shared npm and pnpm Takumi Guard registry with minimumReleaseAge 4320";
assert lib.assertMsg (
  let
    collector = home: home.launchd.agents.quota-collector;
  in
  forgeHome.my.quotaDashboard.enable
  && forgeHome.my.quotaDashboard.host == "forge01"
  && forgeHome.my.quotaDashboard.endpoint == "http://127.0.0.1:43180/v1/metrics"
  && forgeHome.my.quotaDashboard.stack.enable
  && forgeHome.my.quotaDashboard.stack.grafanaPort == 3370
  && forgeHome.my.quotaDashboard.stack.otlpHttpPort == 43180
  && forgeHome.my.quotaDashboard.stack.otlpGrpcPort == 43170
  && forgeHome.my.quotaDashboard.stack.image != "latest"
  && !(lib.hasSuffix ":latest" forgeHome.my.quotaDashboard.stack.image)
  && remilisHome.my.quotaDashboard.enable
  && remilisHome.my.quotaDashboard.host == "remilis"
  && remilisHome.my.quotaDashboard.endpoint == "http://forge01:43180/v1/metrics"
  && !remilisHome.my.quotaDashboard.stack.enable
  && !(remilisHome.launchd.agents ? quota-otel-lgtm)
  && lib.all (home: (collector home).enable && (collector home).domain == "gui" && (collector home).config.KeepAlive)
    [ forgeHome remilisHome ]
  && forgeHome.launchd.agents.quota-otel-lgtm.enable
  && forgeHome.launchd.agents.quota-otel-lgtm.domain == "gui"
  && forgeHome.launchd.agents.quota-serve.enable
  && forgeHome.launchd.agents.quota-serve.domain == "user"
  && forgeHome.launchd.agents.quota-api.enable
  && forgeHome.launchd.agents.quota-api.domain == "user"
  && !(remilisHome.launchd.agents ? quota-serve)
  && !(remilisHome.launchd.agents ? quota-api)
  && lib.hasInfix "127.0.0.1:9090:9090" forgeHome.my.quotaDashboard.stack.composeText
  && lib.hasInfix "127.0.0.1:3370:3000" forgeHome.my.quotaDashboard.stack.composeText
  && lib.hasInfix "0.0.0.0:43180:4318" forgeHome.my.quotaDashboard.stack.composeText
  && lib.hasInfix "GF_SERVER_ROOT_URL=https://forge01.tail99f21.ts.net:3370/" forgeHome.my.quotaDashboard.stack.composeText
) "both hosts must collect quotas as a persistent gui-domain service, and only forge01 may host the aggregation stack and publish Grafana over tailnet HTTPS";
assert lib.assertMsg (
  lib.all (config:
    (deployDaemon config).ProgramArguments == [ deployJob.launcher ]
    && !(lib.hasInfix "/nix/store" (deployPlist config))
    && lib.all (key: !(lib.hasInfix "<key>${key}</key>" (deployPlist config)))
      [ "RunAtLoad" "KeepAlive" "StartInterval" "StartCalendarInterval" "WatchPaths" ])
    [ forge remilis ]
) "both hosts' deploy jobs must run only on demand, and their plists must not change between generations or nix-darwin stops the job during its own activation";
assert lib.assertMsg (
  forgeDeploy.user == "deploy"
  && forgeDeploy.host == "forge01"
  && forgeDeploy.passwordless
  && forgeDeploy.user != forge.system.primaryUser
  && launchctlRules forge == [ "deploy ALL=(root) NOPASSWD: /bin/launchctl kickstart system/${deployJob.label}" ]
) "only the deploy account may start forge01's deploy job; the account that runs coding agents can push to main, so it must not";
assert lib.assertMsg (
  remilisDeploy.user == remilis.system.primaryUser
  && remilisDeploy.host == "remilis"
  && !remilisDeploy.passwordless
  && launchctlRules remilis == [ ]
) "remilis must start its deploy job through sudo, not a passwordless rule: agents run as the primary user, so the rule would hand them root";
pkgs.runCommand "forge01-contract" { } ''
  touch "$out"
''
