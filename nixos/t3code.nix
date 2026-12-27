{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

let
  user = config.paas.user;
  sharedConfig = import ../nixpkgs/claude-code-settings.nix { inherit inputs pkgs; };

  # t3code + its Electron closure are NOT in cache.nixos.org at the node's
  # nixpkgs rev: taken from pkgs, every deploy tried to compile the desktop
  # build on the prod node (12 GB, no swap, shared with RKE2) and never
  # finished. nixpkgs-unstable ships the same 0.1.6 with the whole closure
  # cached for x86_64-linux — the pin the darwin module uses too
  # (nixos-darwin/t3code.nix). claude-code stays on node pkgs: same version
  # and unfree either way, so it is built locally once regardless.
  unstablePkgs = import inputs.nixpkgs-unstable { inherit (pkgs) config system; };
  t3code = unstablePkgs.t3code.override {
    enableClaude = true;
    claude-code = pkgs.claude-code;
    enableCodex = false;
    enableResourceMonitor = false;
  };

  # CLI-only install: upstream always ships the Electron desktop binary and
  # launchers. Drop them from the installed output — only the headless
  # server `t3` and its web UI (phone client) are used. Electron's store
  # paths stay an unused dependency of upstream's unwrapped package; it is
  # substituted from the cache, never built on the prod node.
  t3code-cli = pkgs.symlinkJoin {
    name = "t3code-cli-${t3code.version}";
    paths = [ t3code ];
    postBuild = ''
      rm -f "$out/bin/t3code-desktop"
      rm -rf "$out/Applications" "$out/share/applications"
      find "$out" -name '*.desktop' -delete
    '';
  };

  # Gateway env from the mesh and cluster secret, resolved on every start.
  # NetBird DNS resolves litellm.mesh.<paasDomain>; the service accepts every
  # connected mesh peer and the master key remains the credential. The key is
  # NOT in SOPS: it is a random_password in tf-modules-services/litellm,
  # living in k8s secret litellm-env. No secret copies; admin has NOPASSWD
  # sudo (configuration.nix). Key rotation needs `systemctl --user restart
  # t3code`; the stable mesh URL survives Service and pod recreation.
  # Values go to process env only, never to logs.
  # Interactive use for a direct claude CLI: eval "$(t3code-gateway-env)"
  # (the export lines carry the key — do not run un-evaled into logs).
  gatewayEnv = pkgs.writeShellScriptBin "t3code-gateway-env" ''
    set -euo pipefail
    kubectl="sudo /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml"
    domain="$(sudo ${pkgs.coreutils}/bin/cat ${config.sops.secrets.paasDomain.path})"
    key="$($kubectl -n litellm get secret litellm-env -o jsonpath='{.data.LITELLM_MASTER_KEY}' | base64 -d)"
    # Missing jsonpath data can succeed with empty output — fail instead of
    # exporting a partial URL or an empty token. No values on stderr.
    [ -n "$domain" ] && [ -n "$key" ] || exit 1
    printf 'export ANTHROPIC_BASE_URL=https://litellm.mesh.%s\n' "$domain"
    printf 'export ANTHROPIC_AUTH_TOKEN=%s\n' "$key"
  '';

  t3Start = pkgs.writeShellScript "t3code-start" ''
    set -euo pipefail
    # The user service gets no shell env. Source the same optional MCP key
    # files as Darwin so Claude children inherit them; never print values.
    for f in \
      "/home/${user.name}/.config/sops-nix/gh-token.env" \
      "/home/${user.name}/.config/sops-nix/parallel-api-key.env" \
      "/home/${user.name}/.config/sops-nix/context7-api-key.env"; do
      if [ -f "$f" ]; then . "$f"; fi
    done
    # Assignment must be its own command: eval "$(...)" would swallow a
    # gateway lookup failure (empty substitution, eval returns 0) and start
    # the server with no gateway env. This way set -e aborts and systemd
    # retries every 10s until litellm exists.
    gateway="$(${gatewayEnv}/bin/t3code-gateway-env)"
    eval "$gateway"
    # Bind the node's flannel.1 address: reachable from cluster pods (the
    # NetBird reverse proxy fronts it), not routable from the mesh or the
    # public interface. Canal assigns it at runtime, so resolve it; until
    # RKE2 is up the device is absent and this exits nonzero — systemd retries.
    addr="$(${pkgs.iproute2}/bin/ip -4 -o addr show dev flannel.1 | ${pkgs.gawk}/bin/awk '{print $4}' | ${pkgs.coreutils}/bin/cut -d/ -f1)"
    [ -n "$addr" ] || exit 1
    exec ${t3code-cli}/bin/t3 serve --host "$addr" --port 3773
  '';

  t3PairingUi = pkgs.callPackage ../nixpkgs/t3-pairing-ui.nix { };
  t3TerraformSession = pkgs.callPackage ../nixpkgs/t3-terraform-session.nix { };
  pairingStart = pkgs.writeShellScript "t3-pairing-ui-start" ''
    set -euo pipefail
    addr="$(${pkgs.iproute2}/bin/ip -4 -o addr show dev flannel.1 | ${pkgs.gawk}/bin/awk '{print $4}' | ${pkgs.coreutils}/bin/cut -d/ -f1)"
    [ -n "$addr" ] || exit 1
    domain="$(sudo ${pkgs.coreutils}/bin/cat ${config.sops.secrets.paasDomain.path})"
    exec ${t3PairingUi}/bin/t3-pairing-ui \
      --host "$addr" \
      --port 3774 \
      --t3 ${t3code-cli}/bin/t3 \
      --base-url "https://t3.mesh.$domain"
  '';
in
{
  # User manager must survive the deploy SSH session, or the unit dies on
  # logout. Activation runs loginctl enable-linger; no reboot needed.
  users.users.${user.name}.linger = true;

  # Terraform bearer session for the orchestration API (t3-environments
  # module): issued here at activation, kept in ~/.config/t3-terraform-token
  # (0600). tf-modules-nix/deploy reads it back over its existing SSH as the
  # sensitive t3_terraform_token output — no operator SSH step. Idempotent:
  # a live labelled session plus the file is kept; otherwise revoke + reissue.
  # The token never reaches stdout or the rebuild log.
  system.activationScripts.t3TerraformSession = lib.stringAfter [ "users" ] ''
    ${t3TerraformSession}/bin/t3-terraform-session \
      ${t3code-cli}/bin/t3 ${user.name} /home/${user.name}
  '';

  environment.systemPackages = [
    t3code-cli # t3 CLI on the non-interactive SSH PATH
    gatewayEnv
    pkgs.gh # operator auth for the private wrapper checkout (gh auth login)
  ]
  ++ sharedConfig.packages;

  # Node worker. Remote front door: the NetBird reverse proxy service `t3`
  # (paas layer, tf-root-paas node_admin_services) — https://
  # t3.mesh.<domain>, ops-only, Let's Encrypt cert. `t3 environment link`
  # refuses plain http off-loopback, so the proxy is what makes linking
  # work. The node-local CLI uses http://<flannel.1 address>:3773.
  # Deliberately NOT the mesh IP: a mesh bind would expose the unpaired
  # surface (web UI, descriptor, OAuth registration) to every peer with a
  # policy to the node, bypassing the proxy's group gate. Calico accepts
  # pod->host traffic, so no firewall change is needed either.
  # Cluster DNS is pod-only: expose the Playwright MCP ClusterIP Service on
  # node loopback for T3. Restart if the port-forward drops; never bind other
  # interfaces because the MCP endpoint is unauthenticated.
  systemd.user.services.playwright-mcp-tunnel = {
    description = "Loopback tunnel to the cluster Playwright MCP Service";
    wantedBy = [ "default.target" ];
    after = [ "network.target" ];
    startLimitIntervalSec = 0;
    startLimitBurst = 0;
    serviceConfig = {
      ExecStart = "/run/wrappers/bin/sudo /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml --namespace default port-forward --address 127.0.0.1 service/playwright-mcp 8931:8931";
      Restart = "always";
      RestartSec = 5;
    };
  };

  # The NetBird reverse proxy routes /pairing/ on the existing t3 service to
  # this small page. It runs as admin so the local T3 CLI can mint credentials.
  # Bind flannel.1 only: the proxy's ops group is the authentication boundary.
  systemd.user.services.t3-pairing-ui = {
    description = "T3 Code one-time pairing-token page";
    wantedBy = [ "default.target" ];
    after = [
      "network.target"
      "t3code.service"
    ];
    startLimitIntervalSec = 0;
    startLimitBurst = 0;
    serviceConfig = {
      Type = "simple";
      WorkingDirectory = "%h";
      ExecStart = "${pairingStart}";
      Environment = [
        "PATH=/run/wrappers/bin:/etc/profiles/per-user/${user.name}/bin:/run/current-system/sw/bin:/usr/bin:/bin"
      ];
      Restart = "always";
      RestartSec = 5;
      # No PrivateTmp or other namespace sandboxing: for a user service it
      # implies a user namespace where root is unmapped, so the setuid sudo
      # wrapper cannot read paasDomain ("must be owned by uid 0 and have the
      # setuid bit set") and the unit restart-loops.
    };
  };

  # Never `t3 service install` / `t3 update` — nix owns the lifecycle.
  systemd.user.services.t3code = {
    description = "T3 Code headless server (node worker, behind the NetBird reverse proxy)";
    wantedBy = [ "default.target" ];
    after = [
      "network.target"
      "playwright-mcp-tunnel.service"
    ];
    # No start-rate limit: before the apps layer exists (reset/bootstrap
    # window) the gateway lookup fails; keep retrying until litellm is up.
    startLimitIntervalSec = 0;
    startLimitBurst = 0;
    serviceConfig = {
      Type = "simple";
      WorkingDirectory = "%h";
      ExecStart = "${t3Start}";
      Environment = [
        "T3CODE_MODE=web"
        "T3CODE_PORT=3773"
        "T3CODE_LOG_LEVEL=Info"
        # /run/wrappers/bin for sudo (gateway env); HM per-user bin for the
        # claude wrapper and npx; t3's own wrapper prefixes claude/git/gh.
        "PATH=/run/wrappers/bin:/etc/profiles/per-user/${user.name}/bin:/home/${user.name}/.nix-profile/bin:/run/current-system/sw/bin:/usr/bin:/bin"
      ];
      Restart = "always";
      RestartSec = 10;
      KillMode = "mixed";
      TimeoutStopSec = 90;
      # t3's own unit uses no sandboxing (claude needs PTY/namespaces and
      # the wrapper needs sudo). No MemoryMax: agent children can live in
      # this cgroup and a hard cap would kill the server with them. t3 puts
      # agents in systemd-run --user scopes with their own limits once the
      # user manager is up (linger).
      OOMPolicy = "continue";
      ManagedOOMPreference = "avoid";
      MemoryLow = "1536M";
      OOMScoreAdjust = 100;
    };
  };

  # claude CLI for direct use on the node. ANTHROPIC_BASE_URL/AUTH_TOKEN are
  # NOT here: the mesh domain and key come from t3code-gateway-env (the t3
  # unit env, or eval in a shell). All other settings are shared with macOS.
  home-manager.users.${user.name} = {
    # mutableUserSettings MUST stay true: t3 writes settings.json atomically
    # via mkdtemp beside the RESOLVED target. With false, HM symlinks the file
    # into /nix/store, that mkdtemp fails (EROFS) and the settings service
    # falls back to defaults — linkedEnvironmentsEnabled then reads false and
    # peer links are refused. With true, HM merges static over dynamic on
    # every activation (jq "$dynamic * $static"), so the keys below still win
    # while t3 keeps its own runtime keys. Linking Mac <-> this worker needs
    # the Labs flag on BOTH servers. server.enable stays off: our unit wraps
    # the binary with gateway env and the flannel.1 bind.
    programs.t3code = {
      enable = true;
      package = t3code-cli;
      mutableUserSettings = true;
      # Nix owns the environment name (the old t3-topology name path): the
      # t3-environments module verifies links against it (expected_label).
      userSettings.environmentName = config.networking.hostName;
      userSettings.linkedEnvironmentsEnabled = true;
      userSettings.mcpServers.playwright.url = "http://127.0.0.1:8931/mcp";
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

    programs.claude-code = sharedConfig.programs // {
      enable = true;
      package = pkgs.claude-code;
    };
  };
}
