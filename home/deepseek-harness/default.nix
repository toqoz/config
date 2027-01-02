{ config, pkgs, lib, ... }:
let
  service = {
    port = 3080;
    dataDir = "${config.xdg.dataHome}/deepseek-harness";
  };

  # DS Bot's external API gateway (`/v1/*` and `/mcp`). DS Bot owns the
  # listener: it is off by default and enabled in Settings → Connect → API,
  # which binds 127.0.0.1 on this port. Keep the two in sync by hand.
  dsBotApiPort = 17830;

  tailscaleServe = pkgs.callPackage ../../packages/tailscale-serve.nix {
    tailscale = config.my.tailscale.cli;
  };
  # The runtime's native loader inspects Node machine code and rejects the
  # Nix-built binary. Keep the official binary intact for this application.
  node = pkgs.stdenvNoCC.mkDerivation {
    pname = "deepseek-node";
    version = "24.24.0";
    src = pkgs.fetchurl {
      url = "https://nodejs.org/dist/v24.24.0/node-v24.24.0-darwin-arm64.tar.gz";
      hash = "sha256-pynge3oEeA6vZXVEqwptbCWmSgb4NcvEyvUNn+QSbhQ=";
    };
    dontFixup = true;
    installPhase = ''
      mkdir -p "$out"
      cp -R bin include lib share "$out/"
    '';
    meta = {
      mainProgram = "node";
      platforms = [ "aarch64-darwin" ];
    };
  };

  # The fork declares packageManager: pnpm@11.28.5; pin the exact npm
  # tarball directly instead of using pkgs.pnpm.
  pnpm = pkgs.stdenvNoCC.mkDerivation {
    pname = "pnpm";
    version = "11.28.5";
    src = pkgs.fetchurl {
      url = "https://registry.npmjs.org/pnpm/-/pnpm-11.28.5.tgz";
      hash = "sha256-HvTkR6aHE2VgZPPxdMD0RxmWCgQ6P+IpkWnQjPHb+O4=";
    };
    nativeBuildInputs = [ pkgs.makeWrapper ];
    unpackPhase = ''
      mkdir -p "$out/lib/node_modules/pnpm"
      tar xzf "$src" --strip-components=1 -C "$out/lib/node_modules/pnpm"
    '';
    installPhase = ''
      mkdir -p "$out/bin"
      makeWrapper ${node}/bin/node "$out/bin/pnpm" \
        --add-flags "$out/lib/node_modules/pnpm/bin/pnpm.mjs"
    '';
    meta.mainProgram = "pnpm";
  };

  # The harness runs every shell command as a fresh, non-login `bash -c`, so
  # the only startup file bash reads is BASH_ENV. Export it from the launcher
  # (not from a discovered `.env`, which the harness refuses) so the bash tool,
  # background jobs, and subagent CLIs all inherit the same direnv loading.
  bashEnv = pkgs.writeText "dsh-bash-env.sh" (builtins.readFile ./bash-env.sh);

  package = pkgs.stdenvNoCC.mkDerivation {
    pname = "deepseek-harness";
    version = "1";
    dontUnpack = true;
    dontConfigure = true;
    dontBuild = true;
    installPhase = ''
      runHook preInstall
      mkdir -p "$out/bin"
      install -m 755 ${pkgs.replaceVars ./dsh.sh { node = lib.getExe node; inherit (service) dataDir; inherit bashEnv; }} "$out/bin/dsh"
      install -m 755 ${pkgs.replaceVars ./service.sh {
        inherit (service) dataDir;
        port = toString service.port;
        inherit tailscaleServe;
      }} "$out/bin/deepseek-harness-service"
      runHook postInstall
    '';
    meta = {
      description = "DeepSeek Harness launcher and service";
      mainProgram = "dsh";
    };
  };
in
{
  imports = [ ./token.nix ];

  home.packages = [ package (lib.hiPrio pnpm) ];
  home.sessionVariables.DSH_NODE = lib.getExe node;

  # The service needs its data, state, and log directories before launchd
  # starts it. Installing the app is a separate step owned by the fork ops
  # (`sync.sh --install`), which builds the checkout into a ready generation.
  home.activation.deepseekHarnessDataDir = lib.hm.dag.entryBetween
    [ "setupLaunchAgents" ] [ "writeBoundary" "linkGeneration" ] ''
      (
        umask 077
        run mkdir -p ${lib.escapeShellArgs [ service.dataDir "${service.dataDir}/state" "${service.dataDir}/log" ]}
        run chmod 700 ${lib.escapeShellArgs [ service.dataDir "${service.dataDir}/state" "${service.dataDir}/log" ]}
        run touch ${lib.escapeShellArgs [ "${service.dataDir}/log/stdout.log" "${service.dataDir}/log/stderr.log" ]}
        run chmod 600 ${lib.escapeShellArgs [ "${service.dataDir}/log/stdout.log" "${service.dataDir}/log/stderr.log" ]}
      )
    '';

  launchd.agents.deepseek-harness = {
    enable = true;
    # The `user` domain runs in a Background session, which cannot unlock the
    # login keychain, so keychain-backed tools (gh's token, git's credential
    # helper) fail with errSecInteractionNotAllowed. The `gui` domain runs in
    # the Aqua session, where the keychain is unlocked while the user is
    # logged in. A true logout stops the service; screen lock does not.
    domain = "gui";
    config = {
      ProgramArguments = [ "${package}/bin/deepseek-harness-service" ];
      WorkingDirectory = config.home.homeDirectory;
      EnvironmentVariables.DSH_NODE = lib.getExe node;
      EnvironmentVariables.PATH = lib.concatStringsSep ":" (config.home.sessionPath ++ [
        "${config.home.profileDirectory}/bin"
        "/run/current-system/sw/bin"
        "/usr/bin" "/bin" "/usr/sbin" "/sbin"
      ]);
      RunAtLoad = true;
      KeepAlive = true;
      ThrottleInterval = 10;
      Umask = 63;
      StandardOutPath = "${service.dataDir}/log/stdout.log";
      StandardErrorPath = "${service.dataDir}/log/stderr.log";
    };
  };

  # Publish the DS Bot API gateway on the tailnet. Serve keeps the proxy while
  # the gateway is off (requests then fail with 502); every request still needs
  # one of DS Bot's own Bearer tokens.
  launchd.agents.ds-bot-api-serve = {
    enable = true;
    domain = "user";
    config = {
      ProgramArguments = [ "${tailscaleServe}" (toString dsBotApiPort) ];
      RunAtLoad = true;
      KeepAlive = false;
      # Re-assert the proxy after a Tailscale login or tunnel restart.
      StartInterval = 600;
      ThrottleInterval = 60;
      ProcessType = "Background";
      Umask = 63;
      StandardOutPath = "${service.dataDir}/log/ds-bot-api-serve.log";
      StandardErrorPath = "${service.dataDir}/log/ds-bot-api-serve.log";
    };
  };

  # The morning import verifies the DS Bot fork inside a Bot sandbox, which cannot
  # write the profile it runs from: that profile sits under the DSH data root and
  # DS Bot refuses to grant a Bot access there. The Bot leaves a marker in its own
  # checkout and this helper applies the fork from outside the sandbox. A release
  # change restarts the service to load it; a failed apply keeps the marker so the
  # next interval retries and the log shows what the Bot could not do itself.
  launchd.agents.ds-bot-apply = {
    enable = true;
    domain = "gui";
    config = {
      ProgramArguments = [ "${pkgs.bash}/bin/bash" "${./ds-bot-apply.sh}" ];
      WorkingDirectory = config.home.homeDirectory;
      StartInterval = 300;
      ProcessType = "Background";
      # The apply helper runs the checkout's Node scripts and pnpm wrappers, and
      # this Node is not in the home profile: the launcher reaches it through
      # DSH_NODE instead. Put it on the helper's PATH as well.
      EnvironmentVariables.DSH_NODE = lib.getExe node;
      EnvironmentVariables.PATH = lib.concatStringsSep ":" ([ "${node}/bin" ] ++ config.home.sessionPath ++ [
        "${config.home.profileDirectory}/bin"
        "/run/current-system/sw/bin"
        "/usr/bin" "/bin" "/usr/sbin" "/sbin"
      ]);
      StandardOutPath = "${service.dataDir}/log/ds-bot-apply.log";
      StandardErrorPath = "${service.dataDir}/log/ds-bot-apply.log";
    };
  };
}
