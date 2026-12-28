# Home-manager config shared by the macOS operator host and the NixOS node.
# Platform residuals stay in nixos-darwin/home-manager.nix (zsh/fish/alacritty,
# HM sops templates, git signing, rtk-proxy, docker/libvirt/qemu/zsh/kubelogin)
# and nixos/configuration.nix (sudo kubectl aliases, KUBECONFIG).
# MCP env files are sourced if present: Darwin renders them via HM sops,
# the node via NixOS sops templates (nixos/deploy.nix) at the same paths.
{
  inputs,
  githubUser ? "loic-roux-404",
  userName ? githubUser,
  unstablePkgs ? null,
}:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  unstable =
    if unstablePkgs != null then
      unstablePkgs
    else
      import inputs.nixpkgs-unstable {
        inherit (pkgs) config;
        system = pkgs.stdenv.hostPlatform.system;
      };

  claudeCode = import ../nixpkgs/claude-code-settings.nix { inherit inputs pkgs; };
  agent-lsp = pkgs.callPackage ../nixpkgs/agent-lsp.nix { };
  # Windmill CLI (`wmill`) — not in nixpkgs, packaged from the npm bundle.
  windmill-cli = pkgs.callPackage ../nixpkgs/windmill-cli.nix { };

  # For our MANPAGER env var
  # https://github.com/sharkdp/bat/issues/1145
  manpager = pkgs.writeShellScriptBin "manpager" ''
    sh -c 'col -bx | bat -l man -p'
  '';

  sopsEnvDir = "${config.home.homeDirectory}/.config/sops-nix";

  rtkConfig = ''
    [tracking]
    enabled = true
    history_days = 90

    [display]
    colors = true
    emoji = true
    max_width = 120

    [telemetry]
    enabled = false
    consent_given = false
    consent_date = "1970-01-01T00:00:00+00:00"
  '';
in
{
  home.packages =
    with pkgs;
    [
      bashInteractive

      asciinema
      bat
      cachix
      eza
      fd
      gettext
      gh
      htop
      jq
      yq
      tree
      watch
      nixfmt
      nix-tree
      grpcurl
      coreutils

      # tools
      windmill-cli
      terraform
      pnpm

      # misc lsp
      helm-ls

      # Agent tooling
      agent-lsp
      terraform-mcp-server
      unstable.rtk
    ]
    ++ claudeCode.packages;

  home.file.".inputrc".source = ./.inputrc;

  # rtk config: macOS reads Application Support, linux the XDG config dir.
  home.file."Library/Application Support/rtk/config.toml" =
    lib.mkIf pkgs.stdenv.hostPlatform.isDarwin
      { text = rtkConfig; };
  xdg.configFile."rtk/config.toml" = lib.mkIf (!pkgs.stdenv.hostPlatform.isDarwin) {
    text = rtkConfig;
  };

  home.sessionPath = [ "$HOME/.local/bin" ];

  home.sessionVariables = {
    LANG = "en_US.UTF-8";
    LC_CTYPE = "en_US.UTF-8";
    LC_ALL = "en_US.UTF-8";
    PAGER = "less -FirSwX";
    MANPAGER = "${manpager}/bin/manpager";
    RTK_TELEMETRY_DISABLED = "1";
  };

  programs.bash = {
    enable = true;
    shellOptions = [ ];
    historyControl = [
      "ignoredups"
      "ignorespace"
    ];
    initExtra = (builtins.readFile ./.bashrc) + ''
      # Secrets from sops (HM templates on Darwin, NixOS templates on the
      # node); each file optional so a bare host still gets a shell.
      for f in "${sopsEnvDir}/gh-token.env" "${sopsEnvDir}/parallel-api-key.env" "${sopsEnvDir}/context7-api-key.env"; do
        [ -f "$f" ] && source "$f"
      done
    '';
    shellAliases = {
      gco = "git checkout";
      gcoam = "git add . && git commit --amend && git push --force-with-lease";
      gp = "git push";
      gst = "git status";
      vi = "sudo vim";
    };
  };

  programs.gpg.enable = true;

  programs.direnv = {
    enable = true;

    config = {
      whitelist = {
        prefix = [
          "$HOME/code/go/src/github.com/${githubUser}"
        ];

        exact = [ "$HOME/.envrc" ];
      };
    };
  };

  programs.git = {
    enable = true;
    # Signing stays platform-specific: the private key lives only in the
    # operator Mac's ~/.gnupg (Darwin sets programs.git.signing).
    settings = {
      user.name = userName;
      branch.autosetuprebase = "always";
      color.ui = true;
      core.askPass = ""; # needs to be empty to use terminal for ask pass
      credential.helper = "store"; # want to make this more secure
      github.user = githubUser;
      push.default = "tracking";
      init.defaultBranch = "main";
      gpg.program = "${pkgs.gnupg}/bin/gpg2";
      aliases = {
        cleanup = "!git branch --merged | grep  -v '\\*\\|master\\|develop' | xargs -n 1 -r git branch -d";
        lg = "log --graph --pretty=format:'%Cred%h%Creset -%C(yellow)%d%Creset %s %Cgreen(r) %C(bold blue)<%an>%Creset' --abbrev-commit --date=relative";
        root = "rev-parse --show-toplevel";
      };
    };
    # Rendered by sops on both platforms; git ignores a missing include file.
    includes = [
      { path = "${config.home.homeDirectory}/.config/git/user-email.inc"; }
    ];
  };
}
