{
  lib,
  pkgs,
  config,
  modulesPath,
  ...
}:
let
  imagePkgs = pkgs // {
    lkl = pkgs.lkl.overrideAttrs (old: {
      # Large closures exhaust cptofs' default 100 MiB LKL kernel.
      postPatch = (old.postPatch or "") + ''
        substituteInPlace tools/lkl/cptofs.c \
          --replace-fail 'lkl_start_kernel("mem=100M")' 'lkl_start_kernel("mem=1024M")'
      '';
    });
  };
in
{
  imports = [
    "${toString modulesPath}/profiles/qemu-guest.nix"
  ];
  system.build.qcow = lib.mkForce (
    import "${toString modulesPath}/../lib/make-disk-image.nix" {
      inherit lib config;
      pkgs = imagePkgs;
      diskSize = 16384;
      format = "qcow2-compressed";
      partitionTableType = "hybrid";
    }
  );
}
