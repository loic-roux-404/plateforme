{ lib, config, pkgs, inputs, ... } :

# NetBird client from nixpkgs-unstable, the release the operator Mac runs.
# Observed with the 26.11 default (0.82.0, kernel WireGuard) on this node: it
# never initiated a peer connection on its own outbound traffic (wake-ups
# reached its lazy-connection socket and nothing happened, across a restart)
# and it did not apply NetBird DNS, so litellm.mesh resolved to the public
# ingress. The node only answered peers that connected first.
let unstablePkgs = import inputs.nixpkgs-unstable { inherit (pkgs) config system; };
in
with config.paas;
{
  # Pebble root CA (local env, public cert, tracked at nixos/pebble-root-ca.pem):
  # imported into the host trust store so apiserver OIDC discovery accepts the
  # pebble-issued dex ingress cert. Must be a BUILD-time file — buildcatrust
  # reads certificateFiles during nixos-rebuild build, before any sops secret
  # exists on the node (a sops path here fails the rebuild).
  # Refresh after a pebble CA rotation:
  #   curl -sk https://192.168.2.1:15000/roots/0 > nixos/pebble-root-ca.pem
  security.pki.certificateFiles =
    lib.mkIf config.paas.kube.importLocalAcmeCa
      [ ./pebble-root-ca.pem ];

  # networking.hostName = "localhost-0";

  users.users.${user.name}.hashedPasswordFile = config.sops.secrets.password.path;
  users.users.root.hashedPasswordFile = config.sops.secrets.password.path;

  sops.validateSopsFiles = false;
  sops.defaultSopsFormat = "yaml";
  sops.defaultSopsFile = "/home/${user.name}/secrets.yaml";
  sops.age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" "${config.sops.secrets.nodePrivateKey.path}" ];

  sops.secrets = {
    nodeIp = {};
    nodePrivateKey = {
      neededForUsers = true;
    };
    paasDomain = {};
    password = { neededForUsers = true; };
    dexClientId = {};
    githubActionsDexClientId = {};
    netbirdSetupKey = lib.mkIf mesh.enable { };
    sshAllowlist = lib.mkIf user.sshGate { };

    # MCP credentials + git email, same keys as the wrapper darwin.yaml.
    # Rendered to the same paths the Darwin HM sops templates use, so the
    # shared home-common bash setup and the t3Start wrapper (nixos/t3code.nix)
    # source them unchanged. Keys must exist in the wrapper env yaml
    # (prod.yaml / local.yaml) before this deploy runs.
    gh_token = { owner = user.name; };
    parrallel_api_key = { owner = user.name; };
    context7_api_key = { owner = user.name; };
    email = { owner = user.name; };
  };

  sops.templates."gh-token.env" = {
    owner = user.name;
    path = "/home/${user.name}/.config/sops-nix/gh-token.env";
    content = "export GITHUB_PERSONAL_ACCESS_TOKEN=${config.sops.placeholder.gh_token}";
  };
  sops.templates."parallel-api-key.env" = {
    owner = user.name;
    path = "/home/${user.name}/.config/sops-nix/parallel-api-key.env";
    content = "export PARALLEL_API_KEY='${config.sops.placeholder.parrallel_api_key}'";
  };
  sops.templates."context7-api-key.env" = {
    owner = user.name;
    path = "/home/${user.name}/.config/sops-nix/context7-api-key.env";
    content = "export CONTEXT7_API_KEY='${config.sops.placeholder.context7_api_key}'";
  };
  sops.templates."git-user-email.inc" = {
    owner = user.name;
    path = "/home/${user.name}/.config/git/user-email.inc";
    content = ''
      [user]
      	email = ${config.sops.placeholder.email}
    '';
  };

  services.rke2.configPath = lib.mkForce config.sops.templates."config.yaml".path;

  # rke2 reads its config only at start: without this the phase-2 switch
  # (bootstrap → oidc attr) updates the rendered file but the apiserver keeps
  # running with the old config. Trigger on a store path derived from the
  # template CONTENT (restartTriggers compare paths, not file contents).
  systemd.services.rke2-server.restartTriggers = [
    (pkgs.writeText "rke2-server-config" config.sops.templates."config.yaml".content)
  ];

  # Plan C: the node is a plain NetBird peer (no operator, no routing pods).
  # services.netbird.enable stays UNSET (it would add a second client).
  # nixpkgs 26.11 has no dns.management option: DNS management is a client
  # config field. No sops-install-secrets.service dependency: that unit does
  # not exist here (sops.useSystemdActivation = false) and secrets are already
  # installed by the activation script before units start.
  services.netbird = lib.mkIf mesh.enable {
    package = unstablePkgs.netbird;
    clients.wt0 = {
      interface = "wt0";
      port = 51820;
      # NetBird private DNS resolves the mesh-hosted LiteLLM gateway for the
      # node T3 worker; the public resolvers remain upstream.
      config.DisableDNS = false;
      # Opt THIS device out of lazy connections (NB_LAZY_CONN overrides the
      # account setting per peer). With lazy mode on, this kernel-WireGuard
      # peer only ever answered: outbound traffic reached NetBird's lazy
      # activity socket and no connection was started, so the node reached
      # neither the mesh proxy nor another peer unless they dialled it first.
      # A non-lazy peer holds permanent connections to everything its policies
      # allow, and lazy peers accept them.
      environment.NB_LAZY_CONN = "off";
      # NetBird's local DNS forwarder needs its internal wt0 ports.
      openInternalFirewall = true;
      # openFirewall (default true) opens UDP 51820 for direct WireGuard peers
      login = {
        enable = true;
        setupKeyFile = config.sops.secrets.netbirdSetupKey.path;
      };
    };
  };

  # The hardened NetBird client runs as the netbird-wt0 system user and
  # configures systemd-resolved through polkit (the nixpkgs netbird module
  # ships that rule when services.resolved is enabled). Without polkit every
  # attempt was denied: "failed to apply DNS host manager update: set
  # interface DNS server ...: Permission denied", so mesh names resolved to
  # the public ingress instead of the proxy and the node's T3 worker could not
  # reach litellm.mesh.
  security.polkit.enable = lib.mkIf mesh.enable true;

  # the apiserver answers on the mesh (the public list drops 6443 in phase 3)
  networking.firewall.interfaces.wt0.allowedTCPPorts = lib.mkIf mesh.enable [ 
    80
    443
    2379 # etcd server client API
    2380 # etcd server peer API
    6443 # kube-apiserver
    9345 # RKE2 supervisor / node registration
    10250 # kubelet logs/metrics
   ];

  networking = {
    useNetworkd = true;
    nameservers = [ 
      "1.1.1.1" 
      "1.0.0.1"
      "2606:4700:4700::1111" 
      "2606:4700:4700::1001" 
      "8.8.8.8" 
      "8.8.4.4" 
      "001:4860:4860::8844" 
      "2001:4860:4860::8888"
    ];
  };

  # Structured apiserver authn (dex JWT). Gated: on a fresh local node the
  # issuer is unreachable (dex ships with the paas layer) and a failing OIDC
  # authenticator breaks ALL pod service-account token authn (rke2-canal
  # CrashLoopBackOff, node NotReady). Local bootstrap uses the
  # `deploy-bootstrap` flake attr with the flag off, then re-deploys `deploy`.
  sops.templates."apiserver-auth-config.yaml" =
    lib.mkIf config.paas.kube.apiserverOidcAuthn
      { content = ''
          apiVersion: apiserver.config.k8s.io/v1beta1
          kind: AuthenticationConfiguration
          jwt:
            - issuer:
                url: https://dex.${config.sops.placeholder.paasDomain}
                audiences:
                  - ${config.sops.placeholder.dexClientId}
                  - ${config.sops.placeholder.githubActionsDexClientId}
                audienceMatchPolicy: MatchAny
${lib.optionalString config.paas.kube.importLocalAcmeCa (
  "                certificateAuthority: |\n"
  + lib.concatMapStrings (l: "                  ${l}\n")
    (lib.splitString "\n" (lib.trim (builtins.readFile ./pebble-root-ca.pem)))
)}
              claimMappings:
                username:
                  prefix: ""
                  claim: email
                groups:
                  prefix: ""
                  claim: groups
        ''; };

  sops.templates."config.yaml".content = ''
    with-node-id: true
    # Multi-NIC nodes must pin kubelet/etcd to the service address.
    node-ip: ${config.sops.placeholder.nodeIp}
    # MUST be explicit: the initial image boots rke2 with cluster-domain
    # ${dns.name} (legacy defaultKubeDistribConfigPath). Dropping it here made
    # kube-controller-manager mint SA tokens with iss svc.${dns.name} while the
    # apiserver only trusted svc.cluster.local → "invalid bearer token" for
    # every pod token (calico CNI 401, sandboxes stuck ContainerCreating).
    cluster-domain: ${dns.name}
    advertise-address: ${config.sops.placeholder.nodeIp}
    node-external-ip: "${config.sops.placeholder.nodeIp}"
    cluster-cidr: ${kube.podCIDR}
    service-cidr: ${kube.serviceCIDR}
    # kubelet image GC: default 85/80% of the disk leaves no headroom while a
    # fresh app chart pulls images — pods get evicted mid-install. GC sooner.
    kubelet-arg:
      - "image-gc-high-threshold=70"
      - "image-gc-low-threshold=60"
    # NO node-taint here: rke2 applies register-with-taints only at FIRST
    # registration. A node registered straight into the deploy config (wipe +
    # rebuild, Contabo reinstall) would keep CriticalAddonsOnly forever — the
    # helm-install jobs and every app pod lack that toleration and stay
    # Pending. Single-node cluster: everything must schedule.
    tls-san:
      - "${kube.serviceIp}"
      # - "${config.networking.hostName}" perhaps re enable once wireguard is ready.
      - "${config.sops.placeholder.nodeIp}"
      - "${config.sops.placeholder.paasDomain}"
      ${lib.optionalString mesh.enable ''- "${mesh.host}.mesh.${config.sops.placeholder.paasDomain}"''}
    ${lib.optionalString config.paas.kube.apiserverOidcAuthn ''
      kube-apiserver-extra-mount:
         - '${config.sops.templates."apiserver-auth-config.yaml".path}:/etc/apiserver-auth-config.yaml:ro'
      kube-apiserver-arg=authentication-config: "/etc/apiserver-auth-config.yaml"
    ''}
  '';

  # Public SSH gate (Plan C). The ruleset is a sops template, like the rke2 config
  # above: sops-nix renders it inside setupSecrets, substituting the transient
  # secret `sshAllowlist` (a comma-separated list of IPv4 addresses or CIDRs,
  # written by the network layer), so the addresses never enter the store.
  # nft validates the result: the members of `elements = { ... }` are
  # comma-separated and at least one is required, so an empty or malformed
  # allowlist, or a bad entry, is rejected as a whole.
  sops.templates."sshgate.nft" = lib.mkIf user.sshGate {
    content = ''
      destroy table inet sshgate
      table inet sshgate {
        set allowed {
          type ipv4_addr
          flags interval
          # overlapping, nested or duplicate entries (a CIDR and an address inside
          # it) are merged; without this nft rejects the whole ruleset and the gate
          # would fail open on a valid-looking allowlist
          auto-merge
          elements = { ${config.sops.placeholder.sshAllowlist} }
        }
        chain input {
          type filter hook input priority -10; policy accept;
          ct state established,related accept
          tcp dport 22 iifname != "ens18" accept
          ip saddr @allowed tcp dport 22 accept
          tcp dport 22 drop
        }
      }
    '';
  };

  # Applied during activation after setupSecrets, not by a systemd unit: this
  # repo installs sops secrets through an activation script, and activation
  # re-runs on every switch, so a rotated allowlist takes effect on the deploy
  # that carries it (tf-modules-nix/deploy switches on changed secrets).
  # The gate only narrows: a rejected ruleset or a failed apply destroys the
  # table, so port 22 stays open to every source. Off = destroy the table (a
  # no-op when it does not exist).
  system.activationScripts.ssh-gate = lib.stringAfter [ "setupSecrets" ] (
    if user.sshGate then ''
      echo "ssh-gate: narrowing public SSH to the sops allowlist"
      if ! ${pkgs.nftables}/bin/nft -f ${config.sops.templates."sshgate.nft".path}; then
        echo "ssh-gate: WARNING: empty or invalid allowlist, or failed apply; public SSH stays open to every source" >&2
        ${pkgs.nftables}/bin/nft destroy table inet sshgate || true
      fi
    '' else ''
      ${pkgs.nftables}/bin/nft destroy table inet sshgate || true
    ''
  );

  # The template and the activation snippet use absolute store paths, but the
  # operator still needs `sudo nft list/delete table inet sshgate` on PATH for
  # the documented rollback (nftables.enable stays false: iptables-nft).
  environment.systemPackages = lib.optionals user.sshGate [ pkgs.nftables ];
}
