# t3-terraform-session: issues the node's Terraform bearer session at Nix
# activation (scripts/t3-terraform-session.sh). The deploy module reads the
# token file back over SSH as a sensitive output. writeShellApplication
# shellchecks the script at build time; tests/t3-terraform-session.sh
# exercises it with a fake t3/runuser.
{
  writeShellApplication,
  jq,
  util-linux,
}:
writeShellApplication {
  name = "t3-terraform-session";
  runtimeInputs = [
    jq
    util-linux # runuser
  ];
  text = builtins.readFile ../scripts/t3-terraform-session.sh;
}