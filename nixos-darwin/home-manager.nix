{
  inputs,
  unstablePkgs,
  currentSystemUser,
  githubUser,
  homeManagerModules,
  # Path to the darwin sops file. Defaults to the example placeholder file
  # (sops-defaults/darwin.yaml) so standalone builds work; the private
  # wrapper flake (../secrets) overrides it with the real darwin.yaml.
  secretsSopsFile ? null,
  ...
}:

{
  config,
  lib,
  pkgs,
  ...
}:

let
  gopath = "${config.home.homeDirectory}/Developer/go";
  t3ProviderPkg = pkgs.callPackage ../nixpkgs/t3-provider.nix { };

  shellAliases = {
    gco = "git checkout";
    gcoam = "git add . && git commit --amend && git push --force-with-lease";
    gp = "git push";
    gst = "git status";
    ofinder = "open -a Finder.app";
    opreview = "open -a preview.app";
    rm = "trash";
    vi = "sudo vim";
  };
in
{
  # Shared with the NixOS node: bash/.bashrc/.inputrc, git, gpg, direnv, rtk,
  # the common package set. Platform residuals stay below.
  imports = [
    (import ../home-common {
      inherit inputs unstablePkgs githubUser;
      userName = currentSystemUser;
    })
  ];

  #---------------------------------------------------------------------
  # SOPS secrets — age key derived from ~/.ssh/id_ed25519 (same model as
  # nixpkgs/plateforme-secrets/init-sops.sh, but declarative: sops-nix converts the SSH key
  # itself at activation). Key must have no passphrase.
  #---------------------------------------------------------------------

  sops = {
    age.sshKeyPaths = [ "${config.home.homeDirectory}/.ssh/id_ed25519" ];
    # Real file comes from the ../secrets wrapper flake (secretsSopsFile).
    # Standalone builds (no wrapper) use the tracked example placeholder —
    # decrypts fine with the operator key but values are fake.
    defaultSopsFile = if secretsSopsFile != null then secretsSopsFile else ../sops-defaults/darwin.yaml;
  };

  # Home-manager 22.11 requires this be set. We never set it so we have
  # to use the old state version.
  home.stateVersion = "18.09";

  # Disabled for now since we mismatch our versions. See flake.nix for details.
  home.enableNixpkgsReleaseCheck = false;

  # We manage our own Nushell config via Chezmoi
  home.shell.enableNushellIntegration = false;

  xdg.enable = true;

  #---------------------------------------------------------------------
  # Packages — macOS-only residuals (shared set lives in home-common)
  #---------------------------------------------------------------------

  home.packages = with pkgs; [
    zsh

    e2fsprogs
    libvirt
    qemu

    kubectl
    kubelogin-oidc
    kubernetes-helm
    # Unpublished custom provider; Terraform finds it via ~/.terraformrc below.
    t3ProviderPkg
    # NetBird peer for the operator machine: `make login` runs `netbird up`.
    unstablePkgs.netbird

    docker-client
    docker-credential-helpers

    # misc lsp
    dockerfile-language-server
  ];

  # rtk global integration for VS Code Copilot (--copilot) and Claude Code
  # (default agent; refreshes ~/.claude/RTK.md, which is user-writable).
  # --copilot scopes init to Copilot only, so Claude needs its own invocation.
  # To skip telemetry prompt it's ordered after linkGeneration
  # so the config.toml (home-common) is already symlinked when init reads it
  home.activation.rtkInit = lib.hm.dag.entryAfter [ "writeBoundary" "linkGeneration" ] ''

    if ${unstablePkgs.rtk}/bin/rtk init -g --copilot --auto-patch; then
      echo "rtk: VS Code Copilot integration up to date"
    fi
  '';

  #---------------------------------------------------------------------
  # Env vars and dotfiles
  #---------------------------------------------------------------------

  home.sessionPath = [
    "${gopath}/bin"
  ];

  sops.secrets.gh_token = { };
  sops.secrets.parrallel_api_key = { };
  sops.secrets.context7_api_key = { };

  sops.templates."gh-token.env" = {
    content = "export GITHUB_PERSONAL_ACCESS_TOKEN=${config.sops.placeholder.gh_token}";
    path = "${config.home.homeDirectory}/.config/sops-nix/gh-token.env";
  };

  sops.templates."parallel-api-key.env" = {
    content = "export PARALLEL_API_KEY='${config.sops.placeholder.parrallel_api_key}'";
    path = "${config.home.homeDirectory}/.config/sops-nix/parallel-api-key.env";
  };

  # Exported in every shell; claude-code.nix MCP servers (context7) inherit
  # it from the env instead of a spawn-time wrapper.
  sops.templates."context7-api-key.env" = {
    content = "export CONTEXT7_API_KEY='${config.sops.placeholder.context7_api_key}'";
    path = "${config.home.homeDirectory}/.config/sops-nix/context7-api-key.env";
  };

  home.sessionVariables = {
    EDITOR = "zed --wait";
    DOCKER_HOST = "tcp://127.0.0.1:2375";

    # See: https://github.com/NixOS/nixpkgs/issues/390751
    DISPLAY = "nixpkgs-390751";
  };

  home.file = {
    # Global GitHub Copilot instructions (VS Code reads ~/.github/copilot-instructions.md
    # in every project). Sourced from the ponytail repo so it stays in sync on flake update.
    # NOTE: ~/.copilot/copilot-instructions.md is NOT managed here — it is owned by `rtk init -g`.
    ".github/copilot-instructions.md".source = "${inputs.ponytail}/.github/copilot-instructions.md";
    # Unpublished provider: use the nix-built binary without a devShell or
    # TF_CLI_CONFIG_FILE. direct {} keeps registry installs for other providers.
    ".terraformrc".text = ''
      provider_installation {
        dev_overrides {
          "loic-roux-404/t3" = "${t3ProviderPkg}/bin"
        }
        direct {}
      }
    '';
  };

  #---------------------------------------------------------------------
  # Programs
  #---------------------------------------------------------------------

  # bash/git/direnv/gpg base: home-common. macOS-only aliases merge in.
  programs.bash.shellAliases = {
    ofinder = "open -a Finder.app";
    opreview = "open -a preview.app";
    rm = "trash";
  };

  programs.zsh = {
    enable = true;
    shellAliases = shellAliases;
    dotDir = config.home.homeDirectory;
    initContent = ''
      # Secrets from sops (rendered at activation, see home-manager.nix)
      source ${config.sops.templates."gh-token.env".path};
      source ${config.sops.templates."parallel-api-key.env".path};
      source ${config.sops.templates."context7-api-key.env".path};
    '';
  };

  programs.fish = {
    enable = true;
    shellAliases = shellAliases;
    interactiveShellInit = lib.strings.concatStrings (
      lib.strings.intersperse "\n" ([
        "source ${config.sops.templates."gh-token.env".path}"
        "source ${config.sops.templates."parallel-api-key.env".path}"
        "source ${config.sops.templates."context7-api-key.env".path}"
        "source ${inputs.theme-bobthefish}/functions/fish_prompt.fish"
        "source ${inputs.theme-bobthefish}/functions/fish_right_prompt.fish"
        "source ${inputs.theme-bobthefish}/functions/fish_title.fish"
        (builtins.readFile ./home-manager/config.fish)
        "set -g SHELL ${pkgs.fish}/bin/fish"
        ''
          if test -x /opt/homebrew/bin/brew
            eval (/opt/homebrew/bin/brew shellenv)
          else if test -x /usr/local/bin/brew
            eval (/usr/local/bin/brew shellenv)
          end
        ''
      ])
    );

    plugins =
      map
        (n: {
          name = n;
          src = inputs.${n};
        })
        [
          "theme-bobthefish"
        ];
  };

  programs.alacritty = {
    enable = true;

    settings = {
      env.TERM = "xterm-256color";

      key_bindings = [
        {
          key = "K";
          mods = "Command";
          chars = "ClearHistory";
        }
        {
          key = "V";
          mods = "Command";
          action = "Paste";
        }
        {
          key = "C";
          mods = "Command";
          action = "Copy";
        }
        {
          key = "Key0";
          mods = "Command";
          action = "ResetFontSize";
        }
        {
          key = "Equals";
          mods = "Command";
          action = "IncreaseFontSize";
        }
        {
          key = "Subtract";
          mods = "Command";
          action = "DecreaseFontSize";
        }
      ];
    };
  };

  sops.secrets.email = { };
  sops.templates."git-user-email.inc" = {
    path = "${config.home.homeDirectory}/.config/git/user-email.inc";
    content = ''
      [user]
      	email = ${config.sops.placeholder.email}
    '';
  };

  # Git base config + the user-email.inc include: home-common. Signing is
  # macOS-only: the private key lives in ~/.gnupg here, not on the node.
  programs.git.signing = {
    key = "D48109FA56B4BDCF";
    signByDefault = true;
    format = null;
  };

  programs.go = {
    enable = true;
    env = {
      GOPATH = gopath;
      GOPRIVATE = [ "github.com/${githubUser}" ];
    };
  };

  programs.oh-my-posh = {
    enable = true;
    enableFishIntegration = true;
    enableZshIntegration = false;
    enableBashIntegration = false;
  };

}
