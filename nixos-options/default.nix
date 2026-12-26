{
  lib,
  pkgs,
  config,
  ...
}:

let
  manifest = lib.types.submodule (
    { ... }:
    {
      options = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Whether to create this manifest file.";
        };

        targetDir = lib.mkOption {
          type = lib.types.nonEmptyStr;
          example = lib.literalExpression "manifest.yaml";
          default = "/var/lib/rancher/rke2/server/manifests";
          description = ''
            Name of the symlink (relative to {file}).
            Defaults to the attribute name.
          '';
        };

        content = lib.mkOption {
          type = lib.types.str;
          default = null;
          description = ''
            The source `.yaml` file.
          '';
        };
      };
    }
  );
in
{
  options.paas = {

    aiStack.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Deploy the local AI dev stack home-manager modules (litellm gateway,
        claude-code, vscode chat models). Requires the matching keys in the
        darwin sops file (opencode_api_key, zai_api_key). Disable to bootstrap
        without those providers — the example wrapper does (see skeleton/).
      '';
    };

    aiStack.providerOrder = lib.mkOption {
      type = lib.types.listOf (
        lib.types.enum [
          "opencode"
          "zai"
          "alibaba"
        ]
      );
      default = [
        "alibaba"
        "opencode"
        "zai"
      ];
      description = ''
        Provider priority AND enablement for the litellm gateway. The first
        provider serves every `auto` complexity tier, the others back it in
        order (fallbacks). Rotate when a subscription's weekly quota resets —
        demote an exhausted provider to the end instead of removing it, so
        it still serves when the others fail. An absent provider is disabled:
        its models, aliases and fallback edges disappear from the gateway and
        its sops key is no longer required (cancelled subscription — re-add
        it to the list to restore). Non-empty, each provider at most once.
        Set in the wrapper repo (or any darwin module), then `make bootstrap`
        — the gateway restarts on activation. The cluster image
        (litellm-image) keeps the default order.
      '';
    };

    t3.autoReconnect = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Run the T3 Code reconnect daemon (launchd on the Mac, a systemd user
        timer on the node) every 5 minutes. It re-asserts each environment link
        in `paas.t3.links` with `t3 environment link` (idempotent: already-linked
        environments are left as they are), so a dropped connection to a paired
        peer is re-established. Pairing itself stays a one-time manual step
        (`t3 pair` on the target, then `t3 environment link --pairing-code`); no
        pairing code is stored. Disable to stop the daemon.
      '';
    };

    t3.links = lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            url = lib.mkOption {
              type = lib.types.str;
              description = "Where the other T3 environment answers (mesh URL or NetBird address).";
            };
            access = lib.mkOption {
              type = lib.types.enum [
                "read-only"
                "approval-required"
                "auto-accept-edits"
                "auto"
                "full-access"
              ];
              default = "full-access";
              description = "What this environment's claude agents may do on the linked peer.";
            };
          };
        }
      );
      default = [ ];
      description = ''
        T3 Code environments to keep linked, as code. The node sets the Mac's
        NetBird address here (`http://<mac-peer>:3773`); the Mac's link to the
        node is built from `paas.mesh.baseDomain` and any extra entries here.
        Pair each once manually before the daemon can maintain it.
      '';
    };

    autoRebootOnKernelChange = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Automatically reboot the node after activation when the new system
        generation boots a different kernel than the currently booted one
        (/run/booted-system/kernel). Running a stale kernel after a deploy
        breaks kernel-API-dependent workloads cluster-wide (e.g. kubelet
        subPath bind mounts failing with EINVAL on move_mount). The reboot is
        scheduled via a detached systemd unit after activation completes, so
        it never interrupts activation itself. Consumed on NixOS only.
      '';
    };

    certs = lib.mkOption {
      default = [
        ../nixos-darwin/pebble/cert.crt
      ];
      type = lib.types.listOf (lib.types.path);
      description = "Ca url to fetch and trust (need to be impure)";
    };

    dns.name = lib.mkOption {
      default = "kube.test";
      type = lib.types.str;
      description = "hostname for paas";
    };

    dns.dest-ips = lib.mkOption {
      default = [ "127.0.0.1" ];
      type = lib.types.listOf lib.types.str;
      description = "Target IP address for dns.name (only in local dev)";
    };

    user.name = lib.mkOption {
      default = "admin";
      type = lib.types.str;
      description = "User name";
    };

    user.defaultPassword = lib.mkOption {
      default = "$6$zizou$reVO3q7LFsUq.GT5P5pYFFcpxCo7eTRT5yJTD.gVoOy/FSzHEtXdofvZ7E04Rej.jiQHKaWJB0Qob5FHov1WU/";
      type = lib.types.str;
      description = "Default password for user";
    };

    user.key = lib.mkOption {
      default = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIC94/4uRn429xMGLFWZMyJWlhb5D0L3EoO8HxzN4q1ps loic@Windows-8-Phone.local";
      type = lib.types.str;
      description = "SSH public key for paas.";
    };

    user.emergencyKeys = lib.mkOption {
      default = [ ];
      type = lib.types.listOf lib.types.str;
      description = ''
        Extra SSH public keys authorized next to `paas.user.key` (the
        emergency/rescue keys). They go through the shared `userSshConfig` in
        `nixos/configuration.nix`, so they open `admin` and `reader` alike.
        A public key is not a secret. Generate the pair with
        `ssh-keygen -t ed25519 -a 100 -f ~/.ssh/id_ed25519_paas-rescue -C paas-rescue`
        and keep the private key in the password manager and on an offline backup.
      '';
    };

    user.sshGate = lib.mkOption {
      default = false;
      type = lib.types.bool;
      description = ''
        Narrow public SSH (TCP 22 on the public NIC) to the IPv4 addresses of the
        transient sops secret `sshAllowlist` (a comma-separated list of addresses or
        CIDRs, written by the network layer). The ruleset is the sops template
        `sshgate.nft` (nixos/deploy.nix), rendered by sops-nix and loaded by the
        activation script `ssh-gate` after `setupSecrets` with `nft -f`, so it is
        re-applied at every boot and every switch. `nft` validates the allowlist.
        The gate only narrows: empty or missing allowlist, or a failed apply,
        leaves port 22 open to every source (keys + fail2ban). SSH on wt0 (the
        mesh) is not gated. IPv4 only: SSH over IPv6 to the public address is
        dropped while the gate is on.
      '';
    };

    mesh.enable = lib.mkOption {
      default = false;
      type = lib.types.bool;
      description = ''
        Join the NetBird mesh as a plain WireGuard peer (no operator, no routing).
        On: `services.netbird.clients.wt0` enrols with the transient sops secret
        `netbirdSetupKey` (uploaded by the network layer), NetBird private DNS resolves
        mesh-hosted services, the apiserver is accepted on wt0:6443, and `tls-san`
        gains `<paas.mesh.host>.mesh.<paasDomain>`.
      '';
    };

    mesh.host = lib.mkOption {
      default = "kube";
      type = lib.types.str;
      description = ''
        Name of the kube-apiserver host inside the mesh zone. Rendered as
        `<host>.mesh.<paas base domain>` where the domain is the transient sops secret
        `paasDomain` (the Terraform input `paas_base_domain`), never `dns.name`, which
        is not guaranteed to be the real domain.
      '';
    };

    mesh.baseDomain = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = ''
        The paas base domain (Terraform `paas_base_domain`) on the control host,
        used to build mesh service URLs such as `https://t3.mesh.<domain>` for
        the Mac's T3 environment link to the node. On the node the domain is the
        transient sops secret `paasDomain`; on the Mac it is set here (the
        wrapper injects it). Empty leaves the Mac's node link unset.
      '';
    };

    kube.config = lib.mkOption {
      type = lib.types.path;
      description = "Kubeconfig path";
      default = "/etc/rancher/rke2/rke2.yaml";
    };

    kube.apiserverOidcAuthn = lib.mkOption {
      default = true;
      type = lib.types.bool;
      description = ''
        Wire the structured apiserver authentication config
        (--authentication-config, dex JWT issuer) into rke2. Must stay false
        during local bootstrap: the issuer (dex) is deployed by the paas layer
        and is unreachable on a fresh node, which breaks all pod service-account
        token authn (rke2-canal CrashLoop, node NotReady). The paas reset flow
        deploys phase 1 with the `deploy-bootstrap` attr (false) and re-deploys
        with `deploy` (true) once the paas layer is green.
      '';
    };

    kube.importLocalAcmeCa = lib.mkOption {
      default = false;
      type = lib.types.bool;
      description = ''
        Trust the local pebble ACME root CA (transient sops secret
        `pebbleRootCa`, written by the network layer) in the host trust store.
        Local-env only: lets the apiserver verify the pebble-issued dex ingress
        certificate during OIDC discovery. Contabo uses public CA chains.
      '';
    };

    kube.disableServices = lib.mkOption {
      default = [ ];
      type = lib.types.listOf lib.types.str;
      description = "Disable k8s services eg: traefik,servicelb";
    };

    kube.serverExtraArgs = lib.mkOption {
      default = [ ];
      type = lib.types.listOf lib.types.str;
      description = "Extra arguments for k8s server (ex --flannel-backend=none --disable-network-policy)";
    };

    kube.token = lib.mkOption {
      type = lib.types.str;
      description = "K3s token";
      default = "";
    };

    kube.podCIDR = lib.mkOption {
      type = lib.types.str;
      description = "Pod CIDR";
      default = "10.42.0.0/16";
    };

    kube.podIpv6CIDR = lib.mkOption {
      type = lib.types.str;
      description = "Pod CIDR";
      default = "2001:cafe:42::/56";
    };

    kube.serviceCIDR = lib.mkOption {
      type = lib.types.str;
      description = "svc CIDR. Recommended : 10.43.0.0/16,2001:cafe:43::/112";
      default = "10.43.0.0/16";
    };

    kube.serviceIp = lib.mkOption {
      type = lib.types.str;
      description = "Service IP";
      default = "10.43.0.1";
    };

    kube.addr = lib.mkOption {
      default = "192.168.2.2";
      type = lib.types.str;
      description = "K8s service host";
    };

    kube.serviceHost = lib.mkOption {
      default = "127.0.0.1";
      type = lib.types.str;
      description = "K8s service host";
    };

    kube.servicePort = lib.mkOption {
      type = lib.types.str;
      description = "Service port";
      default = "6443";
    };

    dex.dexClientId = lib.mkOption {
      type = lib.types.str;
      description = "Client ID for Dex";
      default = "dex-paas-org-404";
    };

    cert-manager.version = lib.mkOption {
      type = lib.types.str;
      description = "Cert Manager version";
      default = "1.15.2";
    };

    defaultKubeDistribConfigPath = lib.mkOption {
      type = lib.types.path;
      description = "Default config yaml";
    };

    manifests = lib.mkOption {
      type = lib.types.attrsOf manifest;
      description = "Manifests to apply";
      default = { };
    };
  };

  config = with config.paas; {
    paas.defaultKubeDistribConfigPath = pkgs.writeText "server-config.yaml" ''
      with-node-id: true
      # Multi-NIC nodes must pin kubelet/etcd to the service address.
      node-ip: ${kube.addr}
      cluster-domain: ${dns.name}
      advertise-address: ${kube.addr}
      node-external-ip: ${kube.addr}
      cluster-cidr: ${kube.podCIDR}
      service-cidr: ${kube.serviceCIDR}
      tls-san:
        - ${kube.serviceHost}
        - ${kube.serviceIp}
        - ${kube.addr}
      kube-apiserver-arg=authorization-mode: Node,RBAC
      kube-apiserver-arg=oidc-issuer-url: https://dex.${dns.name}
      kube-apiserver-arg=oidc-client-id: ${dex.dexClientId}
      kube-apiserver-arg=oidc-username-claim: email
      kube-apiserver-arg=oidc-groups-claim: groups
    '';

    paas.manifests."cert-manager.yaml" = {
      enable = true;
      content = ''
        apiVersion: helm.cattle.io/v1
        kind: HelmChart
        metadata:
          name: cert-manager
          namespace: kube-system
        spec:
          name: cert-manager
          targetNamespace: cert-manager
          createNamespace: true
          repo: https://charts.jetstack.io
          chart: cert-manager
          version: ${cert-manager.version}
          backOffLimit: 200
          timeout: 180s
          valuesContent: |-
            crds:
              enabled: true
      '';
    };

    paas.manifests."local-path-storage.yaml" = {
      enable = true;
      content = builtins.readFile (
        builtins.fetchurl {
          url = "https://raw.githubusercontent.com/rancher/local-path-provisioner/v0.0.35/deploy/local-path-storage.yaml";
          sha256 = "sha256-w0oRBGpVXvIsHkEloq2qCQoblUFYhA3hDkqNJ0FanPk=";
        }
      );
    };
  };
}
