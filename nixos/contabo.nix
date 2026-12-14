{ config, lib, ... }:
let
  inherit (config.paas) kube;
in
{

  boot.initrd.availableKernelModules = [
    "ata_piix"
    "uhci_hcd"
    "virtio_pci"
    "virtio_scsi"
    "sd_mod"
  ];
  boot.initrd.kernelModules = [ ];
  boot.kernelModules = [ ];
  boot.extraModulePackages = [ ];

  swapDevices = [ ];

  paas.certs = [ ];

  # Match whatever ethernet device the cloud hypervisor provides (ens18, ens19, ...)
  # and configure it via DHCP. This is robust against PCI-slot reordering.
  systemd.network.networks."10-wan" = {
    matchConfig.Type = "ether";
    networkConfig.DHCP = "yes";
  };

  networking.firewall = {
    # Only 22/80/443 stay public long-term; 6443 stays open until the prod
    # window closes it in BOTH lists (also contabo-master-0; handoff §4g:
    # mesh api_endpoint first, port second).
    allowedTCPPorts = lib.mkForce [ 22 80 443 6443 ];
    # Single node: no cross-node VXLAN (8472). 51820 = NetBird WireGuard; the
    # client's openFirewall (default true) adds it to this same option, so an
    # empty mkForce here would silently drop direct peer connections.
    allowedUDPPorts = lib.mkForce [ 51820 ];
    # Pods reach the apiserver and the kubelet through the node's own address,
    # arriving on a veth interface, never on wt0. These accepts replace 6443 and
    # 10250 in the global list above (single node: loopback stays open for etcd
    # and the rke2 supervisor). Never match the public NIC: with the loose
    # reverse-path check a spoofed private source address would be accepted.
    # extraInputRules would be a silent no-op with the iptables backend.
    extraCommands = lib.concatMapStringsSep "\n" (
      cidr:
      "iptables -A nixos-fw -s ${cidr} ! -i ens18 -p tcp -m multiport --dports 6443,10250 -j nixos-fw-accept"
    ) [ kube.podCIDR kube.serviceCIDR ];
  };
}
