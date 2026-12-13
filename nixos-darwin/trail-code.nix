{
  pkgs,
  lib,
  osConfig,
  ...
}:

let
  trail-code = pkgs.callPackage ../nixpkgs/trail-code.nix { };
in
# paas.aiStack.enable gate — see litellm.nix. External users of the example
# wrapper bootstrap without the AI providers; trail-code needs them for
# `build --deep`, so it belongs behind the same switch.
lib.mkIf (osConfig.paas.aiStack.enable or true) {
  home.packages = [ trail-code ];

  # Structural builds (`trail build` / `check` / `ask` / `map`) are
  # deterministic tree-sitter and need no key. The deep pass calls an LLM
  # for concept nodes + per-symbol summaries — route it through the local
  # litellm gateway (litellm.nix, 127.0.0.1:4000). Workhorse tier, same
  # model claude-code.nix assigns to subagents.
  home.sessionVariables = {
    GRAFT_PROVIDER = "openai"; # OpenAI-compatible wire format
    GRAFT_BASE_URL = "http://127.0.0.1:4000/v1";
    GRAFT_MODEL = "alibaba/deepseek-v4.1-flash-1017";
    # Gateway runs without a master key (localhost trust) — any non-empty
    # value is accepted. Same convention as claude-code.nix apiKeyHelper.
    GRAFT_API_KEY = "litellm-local";
  };
}
