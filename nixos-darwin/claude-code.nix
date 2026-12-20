{
  inputs,
  unstablePkgs,
  lib,
  osConfig,
  ...
}:

let
  # Claude Code → rtk-proxy (rtk-proxy.nix, 127.0.0.1:8080: normalises tool
  # output, cache-align) → litellm gateway (litellm.nix, 127.0.0.1:4000)
  # serving the /v1/messages Anthropic flavor for the GLM coding plan and
  # OpenCode Zen models. Model ids follow the official Z.ai Claude Code
  # setup guide: https://docs.z.ai/devpack/overview — [1m] selects the
  # 1M-context variant.
  glmBaseUrl = "http://127.0.0.1:8080";

  workhorse = "alibaba/glm-5.4";
  frontier = "alibaba/qwen4-max";
  flash = "alibaba/deepseek-v4.1-flash-1017";

in
# paas.aiStack.enable gate — see litellm.nix.
lib.mkIf (osConfig.paas.aiStack.enable or true) {
  programs.claude-code = {
    enable = true;

    package = unstablePkgs.claude-code;

    settings = {
      # "opusplan" alias: plan mode → Opus class, everything else → Sonnet
      # class. Opus maps to kimi-k3.1-pro; Sonnet maps to Zen glm-5.4.
      # Provider-level failover to Z.ai lives in litellm.nix, not here.
      model = "opusplan";

      env = {
        ANTHROPIC_BASE_URL = glmBaseUrl;
        # Map the /model class aliases onto the gateway tiers
        ANTHROPIC_DEFAULT_OPUS_MODEL = "auto";
        ANTHROPIC_DEFAULT_SONNET_MODEL = "auto";
        ANTHROPIC_DEFAULT_HAIKU_MODEL = flash;
        CLAUDE_CODE_SUBAGENT_MODEL = flash;
        # 1M-context plan settings from the Z.ai guide
        CLAUDE_CODE_AUTO_COMPACT_WINDOW = "1000000";
        CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC = "1";
        CLAUDE_CODE_MAX_RETRIES = "2";
        CLAUDE_CODE_AUTO_MODE_MODEL = flash;
        # rtk-proxy/litellm upstream (Zen/GLM) can't run Anthropic server-side
        # auto-mode checks; opt out so the classifier-billing notice never shows
        CLAUDE_CODE_AUTO_MODE_SERVER = "0";
        API_TIMEOUT_MS = "3000000";
      };

      # Proxy runs without a master key (localhost-only), so any non-empty
      # credential is accepted; sent as both Authorization: Bearer and
      # x-api-key.
      apiKeyHelper = "echo litellm-local";

      includeCoAuthoredBy = false;

      # Activated via plugin-id@marketplace-id (see marketplaces below). Works
      # everywhere settings.json is read, including the VS Code extension —
      # unlike the `plugins` option, whose --plugin-dir wrapper only applies
      # when launching the wrapped CLI binary.
      enabledPlugins = {
        "caveman@caveman" = true;
        "ponytail@ponytail" = true;
      };

      # rtk token-optimizer hook. Declarative equivalent of the JSON that
      # `rtk init -g --auto-patch` injects into ~/.claude/settings.json —
      # done here because that file is home-manager-managed (read-only store
      # symlink), so rtk cannot patch it in place.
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

      permissions = {
        defaultMode = "auto";
        allow = [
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

    # chrome-devtools: same MCP as .vscode/mcp.json. context7: up-to-date
    # library docs lookup for agents. context7/github/parallel-search auth
    # comes from the shell env: home-manager.nix sources sops-rendered
    # *-env files (CONTEXT7_API_KEY, GITHUB_PERSONAL_ACCESS_TOKEN,
    # PARALLEL_API_KEY) in every shell, and MCP children inherit claude's
    # env. settings.json lives in the world-readable nix store, so keys must
    # never appear as mcpServers env/arg literals — plain commands only.
    # mcp-remote expands ${VAR} inside --header itself (''${ escapes Nix
    # interpolation), keeping the Bearer key out of argv literals too.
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
        extensionToLanguage = {
          ".nix" = "nix";
        };
      };
      fish = {
        command = "fish-lsp";
        extensionToLanguage = {
          ".fish" = "fish";
        };
      };
      go = {
        command = "gopls";
        args = [ "serve" ];
        extensionToLanguage = {
          ".go" = "go";
        };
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
        extensionToLanguage = {
          ".java" = "java";
        };
      };
      python = {
        command = "pyright-langserver";
        args = [ "--stdio" ];
        extensionToLanguage = {
          ".py" = "python";
        };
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
        extensionToLanguage = {
          ".toml" = "toml";
        };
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
        extensionToLanguage = {
          ".json" = "json";
        };
      };
    };

    marketplaces = {
      ponytail = "${inputs.ponytail}";
      caveman = "${inputs.caveman}";
    };

    # Functional TypeScript/React skills, pinned by flake.lock. Each value is
    # a store directory, so SKILL.md plus its references/ ship together and
    # load only when a task needs them. core-typescript is the base the other
    # two build on; functional-patterns replaces GoF class hierarchies with
    # functions and tagged unions, without pulling in fp-ts.
    skills = {
      core-typescript = "${inputs.frontend-skills}/skills/core-typescript";
      architecture-and-design = "${inputs.frontend-skills}/skills/architecture-and-design";
      react = "${inputs.frontend-skills}/skills/react";
      implementation-functional-patterns = "${inputs.dot-skills}/skills/.curated/implementation-functional-patterns";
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
