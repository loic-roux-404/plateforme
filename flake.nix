{
  description = "Nix configurations for a k8s paas build";

  inputs = {
    # Package sets
    nixpkgs.url = "github:NixOS/nixpkgs/26.05";
    nixpkgs-legacy.url = "github:NixOS/nixpkgs/25.05";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    srvos.url = "github:numtide/srvos";
    nixpkgs-srvos.follows = "srvos/nixpkgs";

    # Environment/system management
    darwin.url = "github:nix-darwin/nix-darwin/nix-darwin-26.05";
    darwin.inputs.nixpkgs.follows = "nixpkgs";

    home-manager = {
      url = "github:nix-community/home-manager/master";
      inputs.nixpkgs.follows = "srvos/nixpkgs";
    };

    nixos-generators = {
      url = "github:nix-community/nixos-generators";
      inputs.nixpkgs.follows = "srvos/nixpkgs";
    };

    # Flake utilities
    flake-compat = {
      url = "github:edolstra/flake-compat";
      flake = false;
    };
    flake-utils.url = "github:numtide/flake-utils";

    sops-nix.url = "github:Mic92/sops-nix";

    theme-bobthefish.url = "github:oh-my-fish/theme-bobthefish/e3b4d4eafc23516e35f162686f08a42edf844e40";
    theme-bobthefish.flake = false;

    # Lazy-senior-dev ruleset for AI agents (Copilot Chat adapter: .github/copilot-instructions.md)
    ponytail = {
      url = "github:DietrichGebert/ponytail";
      flake = false;
    };

    # Ultra-compressed communication mode for Claude Code (plugin with hooks)
    caveman = {
      url = "github:JuliusBrussee/caveman";
      flake = false;
    };

    # Divide-and-conquer system-design skills, /design command and orchestrator.
    system-design-skills = {
      url = "github:proyecto26/system-design-skills";
      flake = false;
    };

    # Composable TypeScript/React skills (CC-BY-4.0). Only the three skills
    # named in claude-code.nix are exposed; the pack also ships Angular/Vue.
    frontend-skills = {
      url = "github:danielteles/awesome-agent-skills";
      flake = false;
    };

    # Functional answers to the GoF catalog, library-free (MIT).
    dot-skills = {
      url = "github:pproenca/dot-skills";
      flake = false;
    };
  };

  outputs =
    {
      self,
      srvos,
      darwin,
      nixos-generators,
      flake-utils,
      ...
    }@inputs:
    let
      inherit (self.lib)
        attrValues
        makeOverridable
        optionalAttrs
        singleton
        nixosSystem
        ;
      nixpkgsDefaults = {
        config = {
          allowUnfree = true;
        };
      };
    in
    {
      lib = inputs.nixpkgs-srvos.lib.extend (
        _: _: {
          mkDarwinSystem = import ./nix-lib/mkDarwinSystem.nix inputs;
        }
      );

      overlays = {
        pkgs-stable = _: prev: {
          pkgs-stable = import inputs.nixpkgs {
            inherit (prev.stdenv) system;
            inherit (nixpkgsDefaults) config;
          };
        };
        pkgs-unstable = _: prev: {
          pkgs-unstable = import inputs.nixpkgs-srvos {
            inherit (prev.stdenv) system;
            inherit (nixpkgsDefaults) config;
          };
        };
        apple-silicon =
          _: prev:
          optionalAttrs (prev.stdenv.system == "aarch64-darwin") {
            # Add access to x86 packages system is running Apple Silicon
            pkgs-x86 = import inputs.nixpkgs-unstable {
              system = "x86_64-darwin";
              inherit (nixpkgsDefaults) config;
            };
          };
        tweaks = _: _: {
          # Add temporary overrides here
        };
        agent-lsp = _: prev: {
          agent-lsp = prev.callPackage ./nixpkgs/agent-lsp.nix { };
        };
      };

      nixosModules = {
        sops = inputs.sops-nix.nixosModules.sops;
        common = srvos.nixosModules.common;
        server = srvos.nixosModules.server;
        home-manager = inputs.home-manager.nixosModules.home-manager;
        os = ./nixos/configuration.nix;
        config = ./nixos-options/default.nix;
        qcowCompressed = ./nixos/qcow-compressed.nix;
        allFormats = nixos-generators.nixosModules.all-formats;
      };

      nixosAllModules = rec {
        default = attrValues self.nixosModules;
        # bootstrap part: apiserver structured authn OFF — the dex issuer only
        # exists after the paas layer (see paas.kube.apiserverOidcAuthn).
        # Merged into both initial images and both deploy-bootstrap attrs.
        bootstrap = {
          paas.kube.apiserverOidcAuthn = false;
        };
        contabo = default ++ [ ./nixos/contabo.nix ];
        # local (libvirt) images: static IP + pebble CA import — see nixos/local.nix
        local = default ++ [ ./nixos/local.nix ];
        deploy = local ++ [ ./nixos/deploy.nix ];
        deployBootstrap = deploy ++ [ bootstrap ];
        deployContabo = default ++ [
          ./nixos/deploy.nix
          ./nixos/contabo.nix
          ./nixos/contabo-master-0.nix
          ./nixos/t3code.nix
        ];
        deployBootstrapContabo = deployContabo ++ [ bootstrap ];
      };

      darwinModules = {
        config = ./nixos-options/default.nix;
        baseUser = ./nixos-darwin/user-default.nix;
        os = ./nixos-darwin/configuration.nix;
      };

      darwinDefaultExtraModules = singleton (
        { pkgs, ... }:
        {
          nixpkgs = nixpkgsDefaults;
          nix.registry.my.flake = inputs.self;
          environment.systemPackages = [
            pkgs.bashInteractive
          ];
        }
      );

      darwinConfigurations = {
        default = self.darwinConfigurations.builder;
        builder = makeOverridable self.lib.mkDarwinSystem ({
          modules = attrValues self.darwinModules;
          extraModules = self.darwinDefaultExtraModules;
          homeManagerModules = [
            inputs.sops-nix.homeManagerModules.sops
            ./nixos-darwin/litellm.nix
            ./nixos-darwin/rtk-proxy.nix
            ./nixos-darwin/claude-code.nix
            ./nixos-darwin/trail-code.nix
            ./nixos-darwin/t3code.nix
          ];
        });

        builder-x86 = self.darwinConfigurations.builder.override {
          extraModules = self.darwinDefaultExtraModules ++ [
            ./nixos-darwin/configuration-x86.nix
          ];
        };
      };
    }
    // flake-utils.lib.eachDefaultSystem (
      baseSystem:
      let
        pkgs = import inputs.nixpkgs-srvos (nixpkgsDefaults // { system = baseSystem; });
        # paas CLI + skeleton wrapper template (nixpkgs/paas-cli.nix).
        # `nix run …#paas -- init <dir>` bootstraps a wrapper — no plateforme
        # checkout needed (see docs/4-distribution.md).
        paasCli = pkgs.callPackage ./nixpkgs/paas-cli.nix { };
      in
      {
        apps.paas = {
          type = "app";
          program = "${paasCli}/paas";
        };

        packages.paasCli = paasCli;

        # T3 pairing page (nixos/t3code.nix user service). `nix build
        # .#t3-pairing-ui` also runs its unit tests in checkPhase.
        packages.t3-pairing-ui = pkgs.callPackage ./nixpkgs/t3-pairing-ui.nix { };

        # Terraform provider for T3 peer links (tf-providers/t3): HTTP mint +
        # WebSocket RPC, no SSH. Consumed via dev_overrides (devShell
        # TF_CLI_CONFIG_FILE); `nix build .#t3-provider` runs its unit tests.
        packages.t3-provider = pkgs.callPackage ./nixpkgs/t3-provider.nix { };

        # Node activation helper: issues the Terraform bearer session and
        # keeps its token file. `nix build .#t3-terraform-session` shellchecks
        # it; tests/t3-terraform-session.sh exercises it with a fake t3.
        packages.t3-terraform-session = pkgs.callPackage ./nixpkgs/t3-terraform-session.nix { };

        # Cluster LiteLLM gateway image — same gateway as the macOS LaunchAgent
        # (nixos-darwin/litellm.nix). CI (.github/workflows/litellm-image.yml,
        # x86_64 runner) pushes it to ghcr.io/<repo>/litellm:latest for the
        # Contabo node; tf-modules-services/litellm deploys it. Per-system like
        # nixosConfigurations: on Apple Silicon this builds the aarch64-linux
        # twin through the linux-builder (local VM / smoke tests).
        packages.litellm-image =
          let
            system = builtins.replaceStrings [ "darwin" ] [ "linux" ] baseSystem;
            linuxPkgs = import inputs.nixpkgs-srvos (nixpkgsDefaults // { inherit system; });
          in
          linuxPkgs.callPackage ./nixpkgs/litellm-gateway.nix {
            unstablePkgs = import inputs.nixpkgs-unstable (nixpkgsDefaults // { inherit system; });
          };

        packages.nixosConfigurations =
          let
            system = builtins.replaceStrings [ "darwin" ] [ "linux" ] baseSystem;
            srvosPackages = import inputs.nixpkgs-srvos (nixpkgsDefaults // { inherit system; });
            srvosPackagesX64 = import inputs.nixpkgs-srvos (nixpkgsDefaults // { system = "x86_64-linux"; });
            legacyPackages = import inputs.nixpkgs-legacy (nixpkgsDefaults // { inherit system; });
            legacyPackagesX64 = import inputs.nixpkgs-legacy (nixpkgsDefaults // { system = "x86_64-linux"; });
            specialArgs = {
              inherit inputs srvosPackages legacyPackages;
            };
            specialArgsX64 = {
              inherit inputs;
              srvosPackages = srvosPackagesX64;
              legacyPackages = legacyPackagesX64;
            };
          in
          {
            ## Libvirt configurations

            initial = nixosSystem {
              inherit system specialArgs;
              modules = self.nixosAllModules.local ++ [ self.nixosAllModules.bootstrap ];
            };

            deploy = nixosSystem {
              inherit system specialArgs;
              modules = self.nixosAllModules.deploy;
            };

            # local bootstrap phase: no apiserver structured authn (see
            # nixosAllModules.deployBootstrap) — steady state is `deploy`
            deploy-bootstrap = nixosSystem {
              inherit system specialArgs;
              modules = self.nixosAllModules.deployBootstrap;
            };

            ## Contabo-specific configurations

            initial-contabo = nixosSystem {
              specialArgs = specialArgsX64;
              system = "x86_64-linux";
              modules = self.nixosAllModules.contabo ++ [ self.nixosAllModules.bootstrap ];
            };

            deploy-contabo = nixosSystem {
              specialArgs = specialArgsX64;
              system = "x86_64-linux";
              modules = self.nixosAllModules.deployContabo;
            };

            # contabo bootstrap phase: same as deploy-contabo but WITHOUT the
            # apiserver structured authn (prod destroy/reapply window — dex does
            # not exist yet, see paas.kube.apiserverOidcAuthn)
            deploy-bootstrap-contabo = nixosSystem {
              specialArgs = specialArgsX64;
              system = "x86_64-linux";
              modules = self.nixosAllModules.deployBootstrapContabo;
            };

            ## Docker configurations
            container = nixosSystem {
              modules = self.nixosAllModules.default ++ [
                nixos-generators.nixosModules.docker
                ./nixos/docker.nix
              ];
            };
          };

        # Development shells
        # Shell environments for development
        # With `nix.registry.my.flake = inputs.self`, development shells can be created by running,
        # e.g., `nix develop my#python`.
        devShells =
          let
            system = baseSystem;
            pkgs = import inputs.nixpkgs-srvos (nixpkgsDefaults // { inherit system; });
            agentLspPkg = pkgs.callPackage ./nixpkgs/agent-lsp.nix { };
            t3ProviderPkg = pkgs.callPackage ./nixpkgs/t3-provider.nix { };
          in
          {
            default = pkgs.mkShell {
              name = "default";
              packages = attrValues {
                inherit (pkgs)
                  nil
                  nixfmt
                  nixos-rebuild
                  pebble
                  cntb
                  kubernetes-helm

                  terraform
                  terragrunt
                  sops
                  ssh-to-age
                  nodejs # supabase auth-keys.js external data source (ES256 key generator)
                  go # terraform-provider-t3 development (tf-providers/t3)
                  ;
                inherit agentLspPkg t3ProviderPkg;
              };
              shellHook = ''
                # SOPS age env from the operator SSH key (ex-platforme-secrets/init-sops;
                # ssh-to-age is a package of this shell).
                export SOPS_AGE_KEY=$(ssh-to-age -private-key < ~/.ssh/id_ed25519)
                export SOPS_AGE_RECIPIENTS=$(ssh-to-age < ~/.ssh/id_ed25519.pub)

                # terraform-provider-t3 via dev_overrides: no registry, the
                # nix-built binary is the only source. Wrapper applies inherit
                # this env (paas runs inside this shell).
                export TF_CLI_CONFIG_FILE="$(mktemp -t tf-cli-config.XXXXXX)"
                cat > "$TF_CLI_CONFIG_FILE" <<EOF
                provider_installation {
                  dev_overrides {
                    "loic-roux-404/t3" = "${t3ProviderPkg}/bin"
                  }
                  direct {}
                }
                EOF
              '';
            };

            builder = pkgs.mkShell {
              name = "builder";
              packages = attrValues {
                inherit (pkgs) bashInteractive nix;
              };
              shellHook = ''
                # Bootstrap moved to the ../secrets wrapper (real secrets via
                # secretsSopsFile + working-tree override). Never switch from
                # here: this repo standalone would activate sops-defaults
                # placeholders. Run: make bootstrap (delegates to ../secrets).
                echo "builder shell: bootstrap is 'make bootstrap' (../secrets wrapper)."
                echo "See Makefile target bootstrap for details."
              '';
            };
          };
      }
    );
}
