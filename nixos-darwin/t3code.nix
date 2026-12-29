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

  # Same pairing page as the node (nixos/t3code.nix), minting CLIENT codes
  # for THIS environment: the page runs the local t3 CLI, and client pairing
  # tokens have no HTTP mint API (the provider's /api/auth/pairing-token is
  # peer-link only), so each machine hosts its own page. Fronted at
  # https://mac.mesh.<domain>/pairing/ (paas: enable_t3_desktop, ui_port).
  # --local-base-url adds a loopback link for the SAME token: a browser on the
  # Mac pairs too, and mac.mesh answers 421 from its own target peer.
  t3PairingUi = pkgs.callPackage ../nixpkgs/t3-pairing-ui.nix { };
  pairingStart = pkgs.writeShellScript "t3-pairing-ui-start" ''
    set -euo pipefail
    # shortcut: 0.0.0.0 also listens on the LAN (macOS firewall is off here);
    # same bind as t3 serve above — the Mac's own mesh IP routes through the
    # tunnel, so a mesh-IP bind is unreachable from the machine itself. The
    # reverse proxy reaches this port on the NetBird IP (peer target).
    exec ${t3PairingUi}/bin/t3-pairing-ui \
      --host 0.0.0.0 \
      --port 3774 \
      --t3 ${t3code-cli}/bin/t3 \
      --base-url "https://mac.mesh.${osConfig.paas.mesh.baseDomain}" \
      --local-base-url "http://127.0.0.1:3773"
  '';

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
    # Bind all interfaces: the Mac's own t3 CLI reaches the server on loopback
    # (NetBird routes the Mac's OWN mesh IP through the tunnel, so a mesh-IP
    # bind is unreachable from the machine itself), and mesh peers reach it on
    # the NetBird IP for the reverse link. Headless: `serve` opens no browser
    # and the desktop app is stripped — the operator drives it from the node UI.
    # shortcut: 0.0.0.0 also listens on the LAN (macOS firewall is off here);
    # switch to a loopback+mesh dual bind when T3 supports more than one host.
    exec ${t3code-cli}/bin/t3 serve --host 0.0.0.0 --port 3773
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
    # environmentName stays operator-owned on the Mac (e.g. "Windows 8 Phone",
    # set in the T3 UI): the t3-environments module verifies links against the
    # declared name (expected_label), it does not set it. The node's name is
    # its hostname (nixos/t3code.nix).
    userSettings.linkedEnvironmentsEnabled = true;
    # litellm models in the picker (T3 ignores gateway-discovered models).
    # driver + enabled are required on an instance: with only `config`,
    # t3's strict parser rejects the whole settings.json ("Missing key
    # providerInstances.claudeAgent.driver") and falls back to defaults.
    userSettings.providerInstances.claudeAgent = {
      driver = "claudeAgent";
      enabled = true;
      config.customModels = [
        sharedConfig.models.auto
        sharedConfig.models.flash
      ];
    };
    # Only the gateway models in the picker: hide T3's bundled Anthropic
    # catalog (exact slugs; T3 has no "hide bundled" switch).
    userSettings.providerModelPreferences.claudeAgent.hiddenModels =
      sharedConfig.models.bundledAnthropic;
    # Hiding does not change what a new thread starts on: without this the
    # provider's bundled default (an Anthropic model the gateway does not
    # serve) is selected.
    userSettings.defaultModelSelection = {
      instanceId = "claudeAgent";
      model = sharedConfig.models.auto;
    };
    # Titles and commit messages use the text-generation model; unset, T3
    # falls back to its bundled claude-haiku-5-5, which the gateway rejects.
    userSettings.textGenerationModelSelection = {
      instanceId = "claudeAgent";
      model = sharedConfig.models.flash;
    };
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

  # Pairing page agent: only when the wrapper injected the mesh domain
  # (paas.mesh.baseDomain). Standalone darwin evals (sops-defaults) keep the
  # default "" and get no page — a base-url of https://mac.mesh. is broken.
  launchd.agents.t3code-pairing = lib.mkIf (osConfig.paas.mesh.baseDomain != "") {
    enable = true;
    config = {
      ProgramArguments = [ "${pairingStart}" ];
      WorkingDirectory = config.home.homeDirectory;
      # The mint subprocess is the t3 CLI (absolute path above); its wrapper
      # still needs the HM profile bin for the tools it prefixes.
      EnvironmentVariables.PATH = "/etc/profiles/per-user/${config.home.username}/bin:/run/current-system/sw/bin:/usr/bin:/bin:/usr/sbin:/sbin";
      RunAtLoad = true;
      KeepAlive = true;
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/T3Code/pairing-stdout";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/T3Code/pairing-stderr";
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

  home.activation.t3codePairingRestart = lib.mkIf (osConfig.paas.mesh.baseDomain != "") (
    lib.hm.dag.entryAfter [ "sops-nix" "setupLaunchAgents" ] ''
      /bin/launchctl kickstart -k gui/$(/usr/bin/id -u)/org.nix-community.home.t3code-pairing \
        && echo "t3code-pairing: page restarted" \
        || echo "t3code-pairing: kickstart failed; rerun: launchctl kickstart -k gui/\$(/usr/bin/id -u)/org.nix-community.home.t3code-pairing" >&2
    ''
  );

}
