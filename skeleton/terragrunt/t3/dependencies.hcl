# The node's bearer session is issued by its Nix activation and read back by
# the deploy: the network layer exposes it as a sensitive output.
dependency "network" {
  config_path = find_in_parent_folders("network/${basename(get_original_terragrunt_dir())}")
}
