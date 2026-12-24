{
  config,
  lib,
  pkgs,
  unstablePkgs,
  osConfig,
  ...
}:

let

  # Local LiteLLM gateway: OpenCode Zen + Z.ai GLM coding plan behind one
  # OpenAI- (/v1/chat/completions) and Anthropic-compatible (/v1/messages)
  # endpoint on 127.0.0.1:4000. No auth (localhost trust, same model as the
  # minio daemon). Clients: claude-code.nix, vscode-agent.nix.
  # Model catalog, routing and the litellm package live in the shared
  # nixpkgs/litellm-gateway.nix — the cluster container (flake package
  # litellm-image) is built from the exact same gateway.
  # Provider priority + enablement. Absent providers are filtered from the
  # gateway and need no sops key — a cancelled subscription can drop its key
  # from darwin.yaml entirely. `or` keeps standalone HM evals working (same
  # as the enable gate below).
  providerOrder =
    osConfig.paas.aiStack.providerOrder or [
      "alibaba"
      "opencode"
      "zai"
    ];
  enabled = p: lib.elem p providerOrder;

  gateway = pkgs.callPackage ../nixpkgs/litellm-gateway.nix { inherit unstablePkgs providerOrder; };

  # Secrets only ever exist in env vars of this wrapper (HM launchd has no
  # `script` option and EnvironmentVariables is not shell-evaluated).
  litellmStart = pkgs.writeShellScript "litellm-start" ''
    set -euo pipefail
    export DISABLE_ADMIN_UI="True"
    ${lib.optionalString (enabled "zai") ''
      export ZAI_API_KEY="$(cat ${config.sops.secrets.zai_api_key.path})"
    ''}
    ${lib.optionalString (enabled "opencode") ''
      export OPENCODE_API_KEY="$(cat ${config.sops.secrets.opencode_api_key.path})"
    ''}
    ${lib.optionalString (enabled "alibaba") ''
      export ALIBABA_TOKEN_API_KEY="$(cat ${config.sops.secrets.alibaba_token_api_key.path})"
    ''}
    export LITELLM_DANGEROUSLY_PERMIT_WEAK_OR_UNSET_MASTER_KEY=true
    # litellm's default aiohttp transport swallows mid-stream connection
    # drops, truncating responses under concurrency ("Part of the response
    # never arrived"). Stock httpx propagates them so clients can retry.
    export DISABLE_AIOHTTP_TRANSPORT="True"
    exec ${gateway.pkg}/bin/litellm \
      --config ${gateway.config} \
      --host 127.0.0.1 \
      --port ${toString gateway.port}
  '';
in
# paas.aiStack.enable gate (nixos-options): external users of the example
# wrapper bootstrap without opencode/zai provider keys — no gateway, no
# sops keys required. `or true` keeps standalone HM evals working.
lib.mkIf (osConfig.paas.aiStack.enable or true) {
  # Consumed by litellm-start (moved here from vscode-agent.nix). Only
  # enabled providers declare their key: a cancelled subscription's key may
  # be absent from darwin.yaml without breaking sops-nix rendering.
  sops.secrets.zai_api_key = lib.mkIf (enabled "zai") { };
  sops.secrets.opencode_api_key = lib.mkIf (enabled "opencode") { };
  sops.secrets.alibaba_token_api_key = lib.mkIf (enabled "alibaba") { };

  # User LaunchAgent (~/Library/LaunchAgents, gui/$(id -u) domain), like the
  # sops-nix agent. KeepAlive self-heals the boot race against sops-nix
  # secret rendering (respawn after launchd's 10s throttle until files exist).
  launchd.agents.litellm = {
    enable = true;
    config = {
      ProgramArguments = [ "${litellmStart}" ];
      RunAtLoad = true;
      KeepAlive = true;
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/Litellm/stdout";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/Litellm/stderr";
    };
  };

  # launchd opens the log paths before running the job: the directory must
  # already exist when the agent is bootstrapped.
  home.activation.litellmLogDir = lib.hm.dag.entryBefore [
    "setupLaunchAgents"
  ] "mkdir -p \"${config.home.homeDirectory}/Library/Logs/Litellm\"";

  home.activation.litellmRestart = lib.hm.dag.entryAfter [ "sops-nix" "setupLaunchAgents" ] ''
    /bin/launchctl kickstart -k gui/$(/usr/bin/id -u)/org.nix-community.home.litellm \
      && echo "litellm: gateway restarted" \
      || echo "litellm: kickstart failed; rerun: launchctl kickstart -k gui/\$(/usr/bin/id -u)/org.nix-community.home.litellm" >&2
  '';
}
