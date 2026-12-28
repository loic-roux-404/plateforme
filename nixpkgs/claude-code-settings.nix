# Claude Code configuration and tools shared by macOS and the NixOS T3 worker.
# Endpoint URLs, credentials, mutable settings and the extra Darwin allow
# rules stay platform-specific. The rtk hook is shared (rtk ships on both
# platforms via home-common); the rtk-proxy itself stays Darwin-only.
{
  inputs,
  pkgs,
}:
let
  flash = "alibaba/deepseek-v4.1-flash-1017";
in
{
  # litellm model ids the claude tiers route to. Shared with the T3 provider
  # config (customModels) so the picker lists gateway models, not Anthropic's.
  models = {
    auto = "auto";
    inherit flash;

    # T3's bundled Anthropic catalog, hidden in the picker so only the gateway
    # models above are offered. T3 has no "hide bundled" switch: the schema is
    # providerModelPreferences.<instance>.{hiddenModels,modelOrder} and matches
    # exact slugs. The catalog comes from a FETCHED manifest
    # (~/.t3/userdata/model-manifest.json, providers.claudeAgent.models), so new
    # models can appear without a t3 bump: re-read that list when one shows up.
    bundledAnthropic = [
      "claude-fable-5-2"
      "claude-fable-5-1"
      "claude-fable-5"
      "claude-haiku-4-5"
      "claude-haiku-5-5"
      "claude-opus-4-5"
      "claude-opus-4-6"
      "claude-opus-4-7"
      "claude-opus-4-8"
      "claude-opus-5"
      "claude-opus-5-5"
      "claude-opus-5-6"
      "claude-sonnet-4-6"
      "claude-sonnet-5"
      "claude-sonnet-5-5"
      "claude-sonnet-5-6"
    ];
  };

  # MCP servers need npx; TypeScript also needs tsserver. Keep these packages
  # outside the aiStack gate so the Darwin editor tools remain available when
  # the example wrapper disables the AI providers.
  packages = with pkgs; [
    nodejs
    typescript
    nil
    fish-lsp
    gopls
    typescript-language-server
    jdt-language-server
    pyright
    terraform-ls
    yaml-language-server
    taplo
    bash-language-server
    vscode-langservers-extracted
  ];

  programs = {
    settings = {
      # opusplan: plan mode runs the frontier "opus" model (kimi-k3.1-pro, the
      # Zen planning/reasoning model), execution runs the auto router ("sonnet").
      # The /model picker dropped its built-in Opus Plan row for everyone
      # (claude-code#89690, >=2.1.243); modelPicker.options re-adds it in append
      # mode (fixed 2.1.345). Read from user settings only — this merged file is.
      model = "opusplan";

      modelPicker.options = [
        {
          model = "opusplan";
          label = "Opus Plan Mode";
          description = "Use Opus in plan mode, Sonnet otherwise";
        }
      ];

      env = {
        ANTHROPIC_DEFAULT_OPUS_MODEL = "kimi-k3.1-pro";
        ANTHROPIC_DEFAULT_SONNET_MODEL = "auto";
        ANTHROPIC_DEFAULT_HAIKU_MODEL = flash;
        CLAUDE_CODE_SUBAGENT_MODEL = flash;
        CLAUDE_CODE_AUTO_COMPACT_WINDOW = "1000000";
        CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC = "1";
        CLAUDE_CODE_MAX_RETRIES = "2";
        CLAUDE_CODE_AUTO_MODE_MODEL = flash;

        API_TIMEOUT_MS = "3000000";
      };

      includeCoAuthoredBy = false;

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

      # Activated via plugin-id@marketplace-id. This works everywhere
      # settings.json is read, unlike the --plugin-dir wrapper.
      enabledPlugins = {
        "caveman@caveman" = true;
        "ponytail@ponytail" = true;
        "system-design-skills@system-design-skills" = true;
      };

      permissions = {
        defaultMode = "auto";
        # Darwin replaces this list wholesale (recursiveUpdate) with its own
        # superset, which also starts with Bash(rtk:*).
        allow = [ "Bash(rtk:*)" ];
        deny = [
          # SOPS ciphertext and local tfstate (plaintext secrets inside)
          "Read(./secrets/*.y*ml)"
          "Read(./.terragrunt/**)"
          "Read(./.env)"
          "Bash(sops -d:*)"
          "Bash(sops decrypt:*)"
          # Host switches stay operator-driven (repo constraint)
          "Bash(darwin-rebuild switch:*)"
          "Bash(nixos-rebuild switch:*)"
        ];
      };
    };

    # MCP auth comes from the process environment. On macOS home-manager.nix
    # sources the sops-rendered *-env files. Never place keys in settings.json
    # or argv literals: they would enter the world-readable Nix store or process
    # list. mcp-remote expands ${VAR} inside --header itself.
    mcpServers = {
      context7 = {
        type = "stdio";
        command = "npx";
        args = [
          "-y"
          "@upstash/context7-mcp"
        ];
      };

      chrome-devtools = {
        type = "stdio";
        command = "npx";
        args = [
          "-y"
          "chrome-devtools-mcp@latest"
          "--isolated"
          "--experimentalPageIdRouting"
          "--screenshotFormat=webp"
          "--screenshotQuality=75"
          "--screenshotMaxWidth=1600"
          "--screenshotMaxHeight=1200"
          "--memoryDebugging"
        ];
      };

      parallel-search = {
        type = "stdio";
        command = "npx";
        args = [
          "-y"
          "mcp-remote"
          "https://search.parallel.ai/mcp"
          "--header"
          "Authorization: Bearer \${PARALLEL_API_KEY}"
        ];
      };
    };

    lspServers = {
      nix = {
        command = "nil";
        extensionToLanguage.".nix" = "nix";
      };
      fish = {
        command = "fish-lsp";
        extensionToLanguage.".fish" = "fish";
      };
      go = {
        command = "gopls";
        args = [ "serve" ];
        extensionToLanguage.".go" = "go";
      };
      typescript = {
        command = "typescript-language-server";
        args = [ "--stdio" ];
        extensionToLanguage = {
          ".ts" = "typescript";
          ".tsx" = "typescriptreact";
          ".js" = "javascript";
          ".jsx" = "javascriptreact";
        };
      };
      java = {
        command = "jdtls";
        extensionToLanguage.".java" = "java";
      };
      python = {
        command = "pyright-langserver";
        args = [ "--stdio" ];
        extensionToLanguage.".py" = "python";
      };
      terraform = {
        command = "terraform-ls";
        args = [ "serve" ];
        extensionToLanguage = {
          ".tf" = "terraform";
          ".tfvars" = "terraform";
        };
      };
      yaml = {
        command = "yaml-language-server";
        args = [ "--stdio" ];
        extensionToLanguage = {
          ".yaml" = "yaml";
          ".yml" = "yaml";
        };
      };
      toml = {
        command = "taplo";
        args = [
          "lsp"
          "stdio"
        ];
        extensionToLanguage.".toml" = "toml";
      };
      bash = {
        command = "bash-language-server";
        args = [ "start" ];
        extensionToLanguage = {
          ".sh" = "shellscript";
          ".bash" = "shellscript";
        };
      };
      json = {
        command = "vscode-json-language-server";
        args = [ "--stdio" ];
        extensionToLanguage.".json" = "json";
      };
    };

    marketplaces = {
      ponytail = "${inputs.ponytail}";
      caveman = "${inputs.caveman}";
      system-design-skills = "${inputs.system-design-skills}";
    };

    # Store directories include each SKILL.md and its references.
    skills = {
      core-typescript = "${inputs.frontend-skills}/skills/core-typescript";
      architecture-and-design = "${inputs.frontend-skills}/skills/architecture-and-design";
      react = "${inputs.frontend-skills}/skills/react";
      implementation-functional-patterns = "${inputs.dot-skills}/skills/.curated/implementation-functional-patterns";
      # Sibling: ../implementation-design-patterns links in the functional skill resolve only when both are installed.
      implementation-design-patterns = "${inputs.dot-skills}/skills/.curated/implementation-design-patterns";
    };

    context = ''
      # Global context

      - Repos in this org carry an `AGENTS.md` — read it before working in a repo.
      - Prefer prefixing shell commands with `rtk` when available.
      - Secrets are SOPS-encrypted; never print decrypted values.
      - Use caveman mode full when available.
      - Use the `gh` CLI for all GitHub operations (issues, PRs, reviews, releases, Actions, gists, view code with gh api). Use structured output: `gh ... --json <fields> --jq <filter>` and read it programmatically.
    '';
  };
}
