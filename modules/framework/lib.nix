# The framework for a cluster repo (template: cluster): axon.lib.mkCluster { inherit self; root = ./.; }
# builds the hosts/ and cluster.toml under root with every module of this flake.
{ inputs, lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  options.axon.root = mkOption {
    type = types.nullOr types.path;
    default = null;
    description = "The folder holding hosts/ and cluster.toml, as a path literal (`./.`), not `self`, whose string context would put the whole repo into every system; null builds no hosts.";
  };

  # flake-parts declares none, and without it two files can't each add a template
  options.flake.templates = mkOption {
    type = types.lazyAttrsOf types.raw;
    default = { };
    description = "Templates for `nix flake init -t`, by name.";
  };

  config.flake.lib.mkCluster =
    { self, root }:
    inputs.flake-parts.lib.mkFlake
      {
        inputs = inputs // {
          inherit self;
        };
      }
      {
        imports = [ (inputs.import-tree ../.) ];
        axon.root = root;
      };

  config.flake.templates.cluster = {
    path = ./_templates/cluster;
    description = "A cluster repo: its hosts, cluster.toml and dotfiles, on axon";
  };
}
