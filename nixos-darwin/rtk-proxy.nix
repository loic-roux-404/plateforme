{
  config,
  lib,
  pkgs,
  osConfig,
  ...
}:

let
  rtk-proxy = pkgs.callPackage ../nixpkgs/rtk-proxy.nix { };
in
# Same gate as litellm.nix (example-wrapper users opt out of the AI stack).
lib.mkIf (osConfig.paas.aiStack.enable or true) {
  home.packages = [ rtk-proxy ];

  # User LaunchAgent like litellm: the proxy is single-user and keeps its
  # state/db under the user's home. This agent is the single owner of the
  # daemon — do not also run `rtk llm-proxy service`/`start` self-management
  # (KeepAlive would fight it / duplicate). `rtk llm-proxy stop` respawns
  # by design; deactivate the agent to stop it for good.
  launchd.agents.rtk-proxy = {
    enable = true;
    config = {
      ProgramArguments = [
        "${rtk-proxy}/bin/rtk-proxy"
        "start"
      ];
      # Chain behind litellm (litellm.nix litellmPort = 4000): rtk-proxy
      # normalises traffic, litellm stays the only provider-facing proxy
      # (AGENTS.md invariant).
      EnvironmentVariables = {
        RTK_PROXY_ANTHROPIC_UPSTREAM = "http://127.0.0.1:4000";
      };
      RunAtLoad = true;
      KeepAlive = true;
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/RtkProxy/stdout";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/RtkProxy/stderr";
    };
  };

  # launchd opens the log paths before running the job: the directory must
  # already exist when the agent is bootstrapped.
  home.activation.rtkProxyLogDir = lib.hm.dag.entryBefore [ "setupLaunchAgents" ] ''
    mkdir -p "${config.home.homeDirectory}/Library/Logs/RtkProxy"
  '';

  home.activation.rtkProxyRestart = lib.hm.dag.entryAfter [ "setupLaunchAgents" ] ''
    /bin/launchctl kickstart -k gui/$(/usr/bin/id -u)/org.nix-community.home.rtk-proxy \
      && echo "rtk-proxy: daemon restarted" \
      || echo "rtk-proxy: kickstart failed; rerun: launchctl kickstart -k gui/\$(/usr/bin/id -u)/org.nix-community.home.rtk-proxy" >&2
  '';
}
