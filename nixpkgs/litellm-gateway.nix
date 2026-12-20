# LiteLLM gateway: OpenCode Zen + Z.ai GLM + Alibaba token plan behind one
# OpenAI- (/v1/chat/completions) and Anthropic-compatible (/v1/messages)
# endpoint. Single source of truth for BOTH consumers:
#   - the macOS LaunchAgent (nixos-darwin/litellm.nix) via passthru.pkg/config
#   - the cluster container (flake package litellm-image, pushed to GHCR by
#     .github/workflows/litellm-image.yml, deployed by tf-modules-services/litellm)
# callPackage: unstablePkgs must be passed explicitly.
{
  pkgs,
  lib,
  unstablePkgs,
}:

let
  litellmPort = 4000;

  opencodeZenBase = "https://opencode.ai/zen/go/v1";
  zaiCodingBase = "https://api.z.ai/api/coding/paas/v4";
  alibabaTokenBase = "https://token-plan.ap-southeast-1.maas.aliyuncs.com/compatible-mode/v1";

  # `openai/<model>` + api_base override is the universal OpenAI-compat
  # routing in litellm 1.75.5 (the `zai/` prefix may not exist there).
  #
  # Zen rejects header-less requests with 400 MissingSessionID
  # (x-opencode-session, https://opencode.ai/docs/go/#where-can-i-use-it):
  # it is a routing-affinity hint, not auth. The gateway is single-user, so
  # one static value is a legitimate session; litellm forwards
  # litellm_params.extra_headers verbatim on OpenAI-compat calls.
  zenSessionId = "5f3e1c2a-7b8d-4e6f-9a0b-1c2d3e4f5a6b";

  mkEntry = apiBase: apiKeyEnv: model: {
    model_name = model;
    litellm_params = {
      model = "custom_openai/${model}";
      api_base = apiBase;
      api_key = "os.environ/${apiKeyEnv}";
    }
    // lib.optionalAttrs (apiBase == opencodeZenBase) {
      extra_headers."x-opencode-session" = zenSessionId;
    };
  };

  # Local alias that maps to a different upstream id (e.g. Claude Code's [1m]
  # 1M-context suffix, which neither Zen nor Z.ai parses on the wire — Z.ai
  # answers "Unknown Model" for glm-5.3[1m] but serves GLM-5.3).
  mkAlias =
    upstream: alias: (mkEntry zaiCodingBase "ZAI_API_KEY" upstream) // { model_name = alias; };

  # OpenCode Zen catalog (union of vscode-agent.nix + claude-code.nix).
  #
  # Every id here was verified with `curl` against
  # https://opencode.ai/zen/go/v1/chat/completions: chat-completions + tool
  # calling both work. Ids that only speak /v1/responses cannot be proxied
  # here — litellm forwards the chat-completions protocol and gets
  # ModelProtocolUnsupported. That rules out grok-4.x, gpt-*-luna,
  # claude-haiku-5-5 and every muse-* model, including muse-wonder-1.0,
  # which is also outside the Go plan (it only answers /zen/v1/responses).
  # See .agents/local-skills/zen-model-onboarding.
  zenModels = [
    "kimi-k3.1-pro" # frontier tier: planning / complex reasoning only
    "deepseek-v4.1-flash" # workhorse tier
  ];

  alibabaTokenModels = [
    "qwen4-max"
    "deepseek-v4.1-flash-1017"
    "glm-5.4"
  ];

  # Z.ai coding catalog: exact-case GLM-5.4 is the Zen GLM 5.4 failover;
  # GLM-5.3-FLASH backs the lowercase Claude Code aliases below.
  glmModels = [
    "GLM-5.4"
    "GLM-5.3-FLASH"
  ];

  # Lowercase aliases for Claude Code env remaps (ANTHROPIC_DEFAULT_*_MODEL),
  # mapped onto the exact-case upstream ids above ([1m] = 1M-window
  # accounting on the Claude Code side only). Lowercase glm-5.4 belongs to
  # Zen; Z.ai keeps the exact-case GLM-5.4 id to avoid duplicate groups.
  glmAliases = [
    (mkAlias "GLM-5.3-FLASH" "glm-5.3-flash")
    (mkAlias "GLM-5.3-FLASH" "glm-5.3-flash[1m]")
  ];

  # Claude Code's [1m] suffix is client-side 1M-context accounting. Zen serves
  # 1M on the plain ids (vscode-agent.nix maxInputTokens) and does not parse
  # that selector, so each alias strips it before the upstream call.
  zenAliases =
    map
      (
        upstream:
        (mkEntry opencodeZenBase "OPENCODE_API_KEY" upstream)
        // {
          model_name = "${upstream}[1m]";
        }
      )
      [
        "glm-5.4"
        "deepseek-v4.1-flash"
        "kimi-k3.1-pro"
      ];

  # Supabase Studio hardcodes gpt-6-luna for every AI feature (apps/studio
  # lib/ai/model.utils.ts) and speaks the Responses API (@ai-sdk/openai
  # default). The real gpt-*-luna ids are Responses-only upstream and cannot
  # be served here, so the alias maps onto the frontier Zen model; litellm
  # bridges /v1/responses to chat-completions. deepseek flash is the failover.
  supabaseAliases = [
    (
      (mkEntry opencodeZenBase "OPENCODE_API_KEY" "kimi-k3.1-pro")
      // {
        model_name = "gpt-6-luna";
      }
    )
  ];

  # Z.ai <-> Zen failover. Litellm fallbacks do not cascade (depth 1).
  fallbackPairs = [
    [
      "gpt-6-luna"
      "deepseek-v4.1-flash"
    ]
    [
      "alibaba/glm-5.4"
      "GLM-5.4"
    ]
    [
      "alibaba/qwen4-max"
      "GLM-5.4"
    ]
    [
      "alibaba/deepseek-v4.1-flash-1017"
      "deepseek-v4.1-flash"
    ]
    # GLM 5.4 on both providers: lowercase = Zen, exact-case = Z.ai.
    [
      "deepseek-v4.1-flash[1m]"
      "alibaba/deepseek-v4.1-flash-1017"
    ]
    [
      "GLM-5.4"
      "alibaba/glm-5.4"
    ]
    # Other Zen groups -> Z.ai
    [
      "kimi-k3.1-pro"
      "alibaba/qwen4-max"
    ]
    [
      "kimi-k3.1-pro[1m]"
      "alibaba/qwen4-max"
    ]
    [
      "deepseek-v4.1-flash"
      "alibaba/deepseek-v4.1-flash-1017"
    ]
    [
      "deepseek-v4.1-flash[1m]"
      "alibaba/deepseek-v4.1-flash-1017"
    ]
  ];

  autoRouter = {
    model_name = "auto";
    litellm_params = {
      model = "auto_router/complexity_router";
      complexity_router_default_model = "alibaba/qwen4-max";
      complexity_router_config = {
        classifier_type = "oss_classifier";
        opensource_classifier_config = {
          provider = "jev";
          model = "jev-1.14";
          api_base = "https://opencode.ai/inference/go/systemone";
          api_key = "os.environ/OPENCODE_API_KEY";
          timeout_ms = 3000;
        };
        tiers = {
          SIMPLE = "alibaba/deepseek-v4.1-flash-1017";
          MEDIUM = "alibaba/glm-5.4";
          COMPLEX = "alibaba/qwen4-max";
          REASONING = "kimi-k3.1-pro";
        };
        classifier_fallback = "default_model";
      };
    };
  };

  litellmConfig = (pkgs.formats.yaml { }).generate "litellm-config.yaml" {
    model_list =
      map (mkEntry opencodeZenBase "OPENCODE_API_KEY") zenModels
      ++ map (mkEntry zaiCodingBase "ZAI_API_KEY") glmModels
      ++ glmAliases
      ++ zenAliases
      ++ supabaseAliases
      ++ map (
        m: (mkEntry alibabaTokenBase "ALIBABA_TOKEN_API_KEY" m) // { model_name = "alibaba/${m}"; }
      ) alibabaTokenModels
      ++ [ autoRouter ];
    router_settings = {
      # Proxy-only key: top-level fallbacks are ignored. Zero same-model
      # retries makes the gateway fail over immediately on 429/5xx.
      fallbacks = map (p: { ${lib.head p} = [ (lib.elemAt p 1) ]; }) fallbackPairs;
      num_retries = 0;
    };
    litellm_settings = {
      drop_params = true;
      # Don't reserve budget for in-flight requests: single-user gateway,
      # reservation only causes false 403s on concurrent calls.
      disable_budget_reservation = true;
      # We don't need this in local context
      safeguards = false;
      safeguards_classifier_model = "deepseek-v4.1-flash";
    };
    # Deliberately no general_settings.master_key: the Mac gateway is
    # localhost-only (no auth); the container gets LITELLM_MASTER_KEY from
    # the Kubernetes secret env (tf-modules-services/litellm).
  };

  # Plain unstable litellm: the old a2a-sdk doCheck=false override (a2a-sdk
  # 0.3.26 pytest failure, 2026-11) is obsolete — a2a-sdk 1.3.0 builds clean
  # upstream, and the override forced a local rebuild of litellm 1.108.0's
  # Rust bridge whose fat-LTO rustc OOMs the linux-builder (SIGKILL).
  litellmPkg = unstablePkgs.litellm;
in
pkgs.dockerTools.buildLayeredImage {
  name = "litellm";
  tag = "latest";
  contents = [
    litellmPkg
    pkgs.cacert
  ];
  config = {
    Cmd = [
      "${litellmPkg}/bin/litellm"
      "--config"
      "${litellmConfig}"
      "--host"
      "0.0.0.0"
      "--port"
      (toString litellmPort)
    ];
    Env = [
      "DISABLE_ADMIN_UI=True"
      # litellm's default aiohttp transport swallows mid-stream connection
      # drops, truncating responses under concurrency ("Part of the response
      # never arrived"). Stock httpx propagates them so clients can retry.
      "DISABLE_AIOHTTP_TRANSPORT=True"
      "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
      "HOME=/tmp"
    ];
    ExposedPorts."${toString litellmPort}/tcp" = { };
  };
  # Consumed by nixos-darwin/litellm.nix (LaunchAgent wrapper).
  passthru = {
    pkg = litellmPkg;
    config = litellmConfig;
    port = litellmPort;
  };
}
