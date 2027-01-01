# terraform-provider-t3: manages T3 Code peer links over the orchestration
# API (HTTP pairing-token mint + WebSocket RPC), no SSH and no remote CLI.
# Consumed through terraform dev_overrides (home-manager ~/.terraformrc);
# never published to a registry. Wire protocol verified against t3 0.1.17.
{ buildGoModule, lib }:
buildGoModule {
  pname = "terraform-provider-t3";
  version = "0.1.0";

  src = lib.fileset.toSource {
    root = ../tf-providers/t3;
    fileset = lib.fileset.unions [
      ../tf-providers/t3/go.mod
      ../tf-providers/t3/go.sum
      ../tf-providers/t3/main.go
      ../tf-providers/t3/internal
    ];
  };

  vendorHash = "sha256-yWpieFfGp7h6kGp48EjxguBdBiidWSJW1LxYJ6dZhuY=";

  # Unit tests run the fake-server client suite; no real t3 needed.
  doCheck = true;
  checkFlags = [ "-skip=TestAcc" ];

  # terraform dev_overrides resolves providers by binary name.
  postInstall = ''
    mv "$out/bin/t3" "$out/bin/terraform-provider-t3"
  '';

  meta.description = "Terraform provider for T3 Code peer links (orchestration API)";
}
