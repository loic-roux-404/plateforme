{
  pkgs,
  unstablePkgs,
  config,
  lib,
  currentSystemUser,
  ...
}:

with config.paas;
{
  system.stateVersion = 5;

  # Static lease of the local libvirt VM (nixos/local.nix pins the same
  # address on the guest). Kills the per-reset DHCP churn that desynced the
  # dnsmasq wildcard, arp lookups and pebble/minio gateway reachability.
  paas.kube.addr = "192.168.2.100";

  users.users.${currentSystemUser} = {
    home = "/Users/${currentSystemUser}";
    openssh.authorizedKeys.keys = [ ];
  };

  users.groups = {
    docker.members = [ currentSystemUser ];
    lxd.members = [ currentSystemUser ];
    wheel.members = [ currentSystemUser ];
  };

  system.primaryUser = currentSystemUser;

  environment.variables = {
    DOCKER_HOST = "tcp://127.0.0.1:2375";
  };

  environment.pathsToLink = [ "/share/fish" ];

  programs.zsh.enable = true;
  programs.zsh.shellInit = ''
    # Nix
    if [ -e '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh' ]; then
      . '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh'
    fi
    # End Nix
  '';

  programs.fish.enable = true;
  programs.fish.shellInit = ''
    # Nix
    if test -e '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.fish'
      source '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.fish'
    end
    # End Nix
  '';

  environment.shells = with pkgs; [
    bashInteractive
    zsh
    fish
  ];
  environment.systemPackages = with pkgs; [
    cachix
    (writeShellApplication {
      name = "linux-builder-ip";
      text = builtins.readFile ./linux-builder-ip.sh;
      runtimeInputs = [ gawk ];
    })
  ];

  services.netbird = {
    enable = true;
    # Default is stable 26.05 pkgs.netbird; take the client from unstable like home-manager does.
    package = unstablePkgs.netbird;
  };

  services.dnsmasq = {
    enable = true;
    addresses = builtins.listToAttrs (
      builtins.map (value: {
        name = ".${dns.name}";
        inherit value;
      }) ([ kube.addr ])
    );
  };

  environment.etc."resolver/${dns.name}".text = "${lib.concatMapStrings (destIp: ''
    nameserver ${destIp}

  '') (dns.dest-ips ++ [ kube.addr ])}";

  launchd.daemons.libvirt = {
    path = [
      pkgs.gcc
      pkgs.qemu
      pkgs.dnsmasq
      pkgs.libvirt
    ];
    serviceConfig = {
      KeepAlive = true;
      RunAtLoad = true;
      ProgramArguments = [
        "${pkgs.libvirt}/bin/libvirtd"
        "-f"
        "/etc/libvirt/libvirtd.conf"
        "-v"
      ];
      WorkingDirectory = "/var/lib/libvirt";
      StandardOutPath = "/var/log/libvirt/libvirt.log";
      StandardErrorPath = "/var/log/libvirt/libvirt-error.log";
    };
  };

  launchd.daemons.virtlogd = {
    serviceConfig = {
      KeepAlive = true;
      RunAtLoad = true;
      WorkingDirectory = "/var/lib/libvirt";
      ProgramArguments = [
        "${pkgs.libvirt}/bin/virtlogd"
        "-d"
      ];
      StandardOutPath = "/var/log/libvirt/virtlogd.log";
      StandardErrorPath = "/var/log/libvirt/virtlogd-error.log";
    };
  };

  launchd.daemons.minio = {
    script = ''
      sudo mkdir -p /var/lib/minio || true

      ${unstablePkgs.silo}/bin/minio server /var/lib/minio \
        --address "192.168.2.1:9000" \
        --console-address "127.0.0.1:9001"
    '';
    serviceConfig = {
      KeepAlive = true;
      RunAtLoad = true;

      WorkingDirectory = "/tmp";
      StandardOutPath = "/var/log/minio.log";
      StandardErrorPath = "/var/log/minio-error.log";
      EnvironmentVariables = {
        MINIO_ROOT_USER = "minioadmin";
        MINIO_ROOT_PASSWORD = "minioadmin";
      };
    };
  };

  launchd.daemons.pebble = {
    serviceConfig = {
      KeepAlive = true;
      RunAtLoad = true;
      ProgramArguments = [
        "${pkgs.pebble}/bin/pebble"
        "-config"
        "/etc/pebble/config.json"
        # Validate through dnsmasq, not the system resolver: while this Mac
        # is a NetBird peer, NetBird's scoped DNS for mesh.<domain> beats
        # /etc/resolver and sends pebble's http-01 dial to the reverse proxy
        # (502) instead of the ingress solver. dnsmasq's wildcard already
        # answers *.kube.test with the ingress IP; -dnsserver bypasses the
        # scoped-resolver precedence for the VA's A/AAAA lookups (TCP).
        "-dnsserver"
        "127.0.0.1:53"
      ];
      WorkingDirectory = "/tmp";
      StandardOutPath = "/var/log/pebble.log";
      StandardErrorPath = "/var/log/pebble-error.log";
    };
  };

  # nix-darwin only runs hardcoded activation entries (postActivation et al),
  # custom names are silently dropped. postActivation runs after launchd, so
  # pebble is loaded; retry because it may not listen yet on first bootstrap.
  system.activationScripts.postActivation.text = ''
    for _ in $(seq 1 10); do
      # roots/0, not intermediates/0: the root is the trust anchor; an
      # intermediate imported as root goes stale on every pebble CA rotation
      curl -sk https://localhost:15000/roots/0 -o /tmp/pebble-ca.pem && break
      sleep 1
    done
    # trustRoot, NOT trustAsRoot: the pebble root is self-signed, and
    # SecTrustSettingsSetTrustSettings rejects trustAsRoot for self-signed
    # certs ("parameters not valid") — the cert lands in the keychain but
    # stays UNTRUSTED, breaking oidc-login/curl against every pebble cert.
    security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain /tmp/pebble-ca.pem
  '';

  environment.etc."libvirt/libvirtd.conf".text = ''
    mode = "direct"
    unix_sock_group = "staff"
    unix_sock_ro_perms = "0770"
    unix_sock_rw_perms = "0770"
    unix_sock_admin_perms = "0770"
    auth_unix_ro = "none"
    auth_unix_rw = "none"
    log_level = 3
    log_outputs="3:stderr"
  '';
  environment.etc."libvirt/qemu.conf".text = ''
    security_driver = "none"
    dynamic_ownership = 0
    remember_owner = 0
  '';
  security.pki.installCACerts = true;
  environment.etc."pebble/config.json".text = builtins.toJSON {
    pebble = {
      listenAddress = "0.0.0.0:14000";
      managementListenAddress = "0.0.0.0:15000";
      certificate = pkgs.writeText "cert" (builtins.readFile ./pebble/cert.crt);
      privateKey = pkgs.writeText "key" (builtins.readFile ./pebble/cert.key);
      httpPort = 80;
      tlsPort = 443;
      ocspResponderURL = "";
      externalAccountBindingRequired = false;
    };
  };

  nix.settings = {
    trusted-users = [ "@admin" ];
    keep-derivations = true;
    keep-outputs = true;
    # https://github.com/NixOS/nix/issues/7273
    auto-optimise-store = false;
    extra-platforms = [ "x86_64-linux" ];
    allowed-uris = [ "raw.githubusercontent.com" ];
    experimental-features = "nix-command flakes";
  };

  nix.gc = {
    automatic = true;
    interval = {
      Weekday = 0;
      Hour = 0;
      Minute = 0;
    };
    options = "--delete-older-than 30d";
  };
  nix.linux-builder = {
    enable = true;
    maxJobs = 2;
    package = lib.mkDefault pkgs.darwin.linux-builder;
    ephemeral = lib.mkDefault false;
    config = (
      # `pkgs` must be taken here: without it every `pkgs.` below resolves to
      # the Darwin package set of the outer module (htop was a Mach-O binary)
      { lib, pkgs, ... }:
      {

        virtualisation.docker.enable = true;
        virtualisation.docker.daemon.settings = {
          hosts = [ "tcp://0.0.0.0:2375" ];
        };
        # vmnet shared networking
        # Fix the lease to retrieve guest ip after with linux-builder-ip
        virtualisation.qemu.networkingOptions = [
          "-netdev"
          "vmnet-shared,id=shared.0"
          "-device"
          "virtio-net-pci,netdev=shared.0,addr=0x9,mac=de:ad:be:ef:aa:bb"
        ];
        networking.firewall.enable = lib.mkForce false;
        networking.firewall.allowedTCPPorts = [ 2375 ];
        virtualisation.forwardPorts = lib.mkForce [
          {
            from = "host";
            guest.port = 22;
            host.port = 31022;
          }
          {
            from = "host";
            guest.port = 2375;
            host.port = 2375;
          }
        ];
        security.sudo.wheelNeedsPassword = false;
        # shortcut: no timesyncd module in this eval — sync clock via HTTP
        # Date header instead; guest clock drifts ~days behind after host sleep
        systemd.services.vm-time-sync = {
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          serviceConfig.Type = "oneshot";
          # plain HTTP on purpose: TLS fails while the clock is still wrong.
          # curl by store path: a system unit's PATH holds no curl, and the bare
          # call failed every hour ("curl: command not found") since this unit exists.
          # captive.apple.com answers from a CDN cache (max-age of one year): its
          # Date is the time the copy was made, so Age is added. The clock is only
          # stepped forward, so a stale answer can never move it back.
          script = ''
            headers=$(${pkgs.curl}/bin/curl -fsI --max-time 10 http://captive.apple.com | tr -d '\r')
            d=$(printf '%s\n' "$headers" | sed -n 's/^[Dd]ate: //p')
            a=$(printf '%s\n' "$headers" | sed -n 's/^[Aa]ge: //p')
            t=
            if [ -n "$d" ]; then
              t=$(date -u -d "$d + ''${a:-0} seconds" +%s 2>/dev/null) || t=
            fi
            [ -n "$t" ] || { echo "vm-time-sync: no usable Date header from the time source" >&2; exit 1; }
            now=$(date -u +%s)
            if ((t > now + 5)); then
              date -u -s "@$t"
            elif ((t < now - 5)); then
              echo "vm-time-sync: time source is $((now - t)) s behind this clock; not stepping back" >&2
            fi
          '';
        };
        systemd.timers.vm-time-sync = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "1min";
            OnUnitActiveSec = "1h";
          };
        };
        environment.systemPackages = [
          pkgs.htop
        ];
        users.users.builder.extraGroups = lib.mkForce [
          "docker"
          "wheel"
        ];
        users.users.builder.openssh.authorizedKeys.keys = [ user.key ];
      }
    );
  };

  nix.enable = true;
}
