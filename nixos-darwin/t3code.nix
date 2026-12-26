{
  config,
  inputs,
  lib,
  pkgs,
  unstablePkgs,
  osConfig,
  ...
}:

let
  sharedConfig = import ../nixpkgs/claude-code-settings.nix { inherit inputs pkgs; };

  # CLI-only T3 Code (pingdotgg/t3code, pinned nixpkgs-unstable). The t3
  # thread CLI does NOT auto-spawn a server: it discovers the running one
  # via ~/.t3/userdata/server-runtime.json, so this agent runs `t3 serve`
  # headless on localhost. Local CLI needs no pairing — it self-issues a
  # short-lived full-access MCP session. Never run `t3 service install`
  # (label com.t3tools.t3code.service would fight this HM-owned agent) or
  # `t3 update` — nix owns the lifecycle, same rule as rtk-proxy.nix.
  # enableClaude prefixes the claude CLI onto every t3 binary's PATH;
  # enableCodex off — claude is the only provider used here.
  t3code = unstablePkgs.t3code.override {
    enableClaude = true;
    claude-code = unstablePkgs.claude-code;
    enableCodex = false;
    enableResourceMonitor = false; # desktop sidecar, useless headless
  };

  # CLI-only install: upstream always ships the Electron desktop binary, a
  # .app bundle and a .desktop launcher. Drop them from the installed output
  # — only the headless server `t3` and its web UI (phone client) are used.
  # Electron's store paths stay an unused dependency of upstream's unwrapped
  # package (cached, never built here); nothing executes them.
  t3code-cli = pkgs.symlinkJoin {
    name = "t3code-cli-${t3code.version}";
    paths = [ t3code ];
    postBuild = ''
      rm -f "$out/bin/t3code-desktop"
      rm -rf "$out/Applications" "$out/share/applications"
      find "$out" -name '*.desktop' -delete
    '';
  };

  # launchd agents get no shell env. t3 passes its own environment to the
  # claude children it spawns, so source the sops MCP key files here (same
  # files the shell init sources, home-manager.nix) — otherwise context7 /
  # parallel-search / github MCP auth is missing in t3 threads. Values are
  # never printed, only exported (litellm.nix wrapper pattern).
  t3Start = pkgs.writeShellScript "t3-start" ''
    set -euo pipefail
    for f in \
      "${config.home.homeDirectory}/.config/sops-nix/gh-token.env" \
      "${config.home.homeDirectory}/.config/sops-nix/parallel-api-key.env" \
      "${config.home.homeDirectory}/.config/sops-nix/context7-api-key.env"; do
      if [ -f "$f" ]; then . "$f"; fi
    done
    # Bind the NetBird mesh IP (not loopback) so the node and other peers can
    # reach this worker for the reverse link. Headless: `serve` opens no browser
    # and the desktop app is stripped — the operator drives it from the node UI.
    # Resolve at start; until NetBird is up this exits nonzero and launchd retries.
    ip="$(${unstablePkgs.netbird}/bin/netbird status --json 2>/dev/null \
      | ${pkgs.jq}/bin/jq -r '.netbirdIp // empty' | ${pkgs.coreutils}/bin/cut -d/ -f1)"
    [ -n "$ip" ] || exit 1
    exec ${t3code-cli}/bin/t3 serve --host "$ip" --port 3773
  '';

  # Mac -> node link built from the mesh domain, plus any extra declared links.
  # The reconnect daemon re-asserts these (idempotent); pairing is manual once.
  reconnectLinks =
    lib.optional (osConfig.paas.mesh.baseDomain != "") {
      url = "https://t3.mesh.${osConfig.paas.mesh.baseDomain}";
      access = "full-access";
    }
    ++ osConfig.paas.t3.links;
  t3Reconnect = pkgs.writeShellScript "t3code-reconnect" ''
    set -u
    ${lib.concatMapStringsSep "\n" (l: ''
      ${t3code-cli}/bin/t3 environment link ${lib.escapeShellArg l.url} --access ${lib.escapeShellArg l.access} || true
    '') reconnectLinks}
  '';
in
# paas.aiStack.enable gate — see litellm.nix. t3 drives the claude CLI
# against the local gateway, so it belongs behind the same switch.
lib.mkIf (osConfig.paas.aiStack.enable or true) {
  # mutableUserSettings MUST stay true: t3 writes settings.json atomically
  # via mkdtemp beside the RESOLVED target. With false, HM symlinks the file
  # into /nix/store, that mkdtemp fails (EACCES) and `t3 serve` dies at
  # startup (ServerSettingsError, launchd restart loop); the CLI's settings
  # read then falls back to defaults, so linkedEnvironmentsEnabled reads
  # false and `t3 environment link` says "Linked environments is off".
  # With true, HM merges static over dynamic on every activation (jq
  # "$dynamic * $static"): the keys below still win, t3 keeps its runtime
  # keys. Linking Mac <-> Contabo worker needs this Labs flag on BOTH
  # servers. server.enable stays off: our own LaunchAgent wraps the binary
  # with the sops env it needs.
  programs.t3code = {
    enable = true;
    package = t3code-cli;
    mutableUserSettings = true;
    userSettings.linkedEnvironmentsEnabled = true;
    # litellm models in the picker (T3 ignores gateway-discovered models).
    userSettings.providerInstances.claudeAgent.config.customModels = [
      sharedConfig.models.auto
      sharedConfig.models.flash
    ];
  };

  launchd.agents.t3code = {
    enable = true;
    config = {
      ProgramArguments = [ "${t3Start}" ];
      # launchd cwd defaults to /; provider sessions without an explicit
      # project would run claude there.
      WorkingDirectory = config.home.homeDirectory;
      # enableClaude only fixes claude discovery; the claude wrapper's rtk
      # hook and the npx MCP servers need the HM profile bin too (launchd
      # default PATH has neither it nor /run/current-system/sw/bin).
      EnvironmentVariables.PATH = "/etc/profiles/per-user/${config.home.username}/bin:/run/current-system/sw/bin:/usr/bin:/bin:/usr/sbin:/sbin";
      RunAtLoad = true;
      KeepAlive = true;
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/T3Code/stdout";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/T3Code/stderr";
    };
  };

  # 5-min reconnect daemon (paas.t3.autoReconnect). Re-asserts the Mac's links
  # (node + any extra) so a dropped connection to a paired peer is re-established.
  launchd.agents.t3code-reconnect =
    lib.mkIf (osConfig.paas.t3.autoReconnect && reconnectLinks != [ ])
      {
        enable = true;
        config = {
          ProgramArguments = [ "${t3Reconnect}" ];
          StartInterval = 300;
          RunAtLoad = true;
          WorkingDirectory = config.home.homeDirectory;
          EnvironmentVariables.PATH = "/etc/profiles/per-user/${config.home.username}/bin:/run/current-system/sw/bin:/usr/bin:/bin:/usr/sbin:/sbin";
          StandardOutPath = "${config.home.homeDirectory}/Library/Logs/T3Code/reconnect-stdout";
          StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/T3Code/reconnect-stderr";
        };
      };

  # launchd opens the log paths before running the job: the directory must
  # already exist when the agent is bootstrapped (litellm.nix pattern).
  home.activation.t3codeLogDir = lib.hm.dag.entryBefore [
    "setupLaunchAgents"
  ] "mkdir -p \"${config.home.homeDirectory}/Library/Logs/T3Code\"";

  home.activation.t3codeRestart = lib.hm.dag.entryAfter [ "sops-nix" "setupLaunchAgents" ] ''
    /bin/launchctl kickstart -k gui/$(/usr/bin/id -u)/org.nix-community.home.t3code \
      && echo "t3code: server restarted" \
      || echo "t3code: kickstart failed; rerun: launchctl kickstart -k gui/\$(/usr/bin/id -u)/org.nix-community.home.t3code" >&2
  '';

}
