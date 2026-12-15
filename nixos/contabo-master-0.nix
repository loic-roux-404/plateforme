{ lib, ... }: {
  # Unique OS hostname = the NetBird peer name (kube.mesh A-record lookup by
  # name). Without it the node stays "nixos" — the SAME peer name as the local
  # VM in the shared NetBird account, and the lookup would match both.
  networking.hostName = lib.mkForce "contabo-master-0";
  # system.preSwitchChecks = lib.mkForce {};
  # Plan C: the prod node is a plain NetBird peer. deploy-contabo includes this
  # file (flake.nix); the local VM enables it in local.nix.
  paas.mesh.enable = true;

  networking = {
    interfaces.ens18.useDHCP = true;
    firewall = {
      interfaces.ens18 = {
        # Same list as nixos/contabo.nix; the prod window closes 6443 in both
        # (handoff §4g: mesh api_endpoint first, port second).
        allowedTCPPorts = lib.mkForce [
          22
          80
          443
          6443
        ];
      };
    };
  };
}
