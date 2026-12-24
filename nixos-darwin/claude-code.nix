{
  inputs,
  pkgs,
  unstablePkgs,
  lib,
  osConfig,
  ...
}:

let
  # Claude Code → rtk-proxy (rtk-proxy.nix, 127.0.0.1:8080: normalises tool
  # output, cache-align) → litellm gateway (litellm.nix, 127.0.0.1:4000)
  # serving the /v1/messages Anthropic flavor for the GLM coding plan and
  # OpenCode Zen models.
  glmBaseUrl = "http://127.0.0.1:8080";
  sharedConfig = import ../nixpkgs/claude-code-settings.nix { inherit inputs pkgs; };

in
# paas.aiStack.enable gate — see litellm.nix.
lib.mkIf (osConfig.paas.aiStack.enable or true) {
  programs.claude-code = sharedConfig.programs // {
    enable = true;

    package = unstablePkgs.claude-code;

    # Writable ~/.claude/settings.json (jq-merged at activation) so in-app
    # writes like the /model picker don't hit EACCES on the store symlink.
    # Declared keys still win on every `make bootstrap`; undeclared keys
    # survive until then.
    mutableSettings = true;

    settings = lib.recursiveUpdate sharedConfig.programs.settings {
      env.ANTHROPIC_BASE_URL = glmBaseUrl;

      # Proxy runs without a master key (localhost-only), so any non-empty
      # credential is accepted; sent as both Authorization: Bearer and
      # x-api-key.
      apiKeyHelper = "echo litellm-local";

      # rtk token-optimizer hook. Declarative equivalent of the JSON that
      # `rtk init -g --auto-patch` injects into ~/.claude/settings.json.
      hooks.PreToolUse = [
        {
          matcher = "Bash";
          hooks = [
            {
              type = "command";
              command = "rtk hook claude";
            }
          ];
        }
      ];

      permissions.allow = [
        "Bash(rtk:*)"
        "Bash(git status:*)"
        "Bash(git diff:*)"
        "Bash(git log:*)"
        "Bash(git show:*)"
        "Bash(nix eval:*)"
        "Bash(nix build:*)"
        "Bash(nix flake check:*)"
        "Bash(nixfmt:*)"
        "Bash(terragrunt plan:*)"
        "Bash(terragrunt output:*)"
        "Bash(make login)"
        # Exact match: --base-url/--token/--plain-secrets variants stay classifier-gated.
        "Bash(wmill sync push --yes)"
      ];
    };
  };
}
