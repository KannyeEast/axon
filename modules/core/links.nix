# Contract: axon.links. Pages of what this host relies on outside the cluster, listed by
# whatever relies on it, in groups by purpose. The gateway shows every host's on its start page,
# through axon.clusterLinks.
{ lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  flake.modules.nixos.core =
    { config, ... }:
    {
      options.axon.links = mkOption {
        default = { };
        description = "Name to admin page.";
        type = types.attrsOf (
          types.submodule {
            options = {
              url = mkOption {
                type = types.str;
                description = "The page's address.";
              };
              group = mkOption {
                type = types.str;
                default = "Admin";
                description = "The heading it is listed under.";
              };
            };
          }
        );
      };

      options.axon.clusterLinks = mkOption {
        type = types.attrsOf types.raw;
        readOnly = true;
        default = lib.concatMapAttrs (
          name: _:
          if name == config.axon.host.name then
            config.axon.links
          else
            config.axon.cluster.nodes.${name}.config.axon.links
        ) config.axon.cluster.hosts;
        defaultText = "every host's axon.links";
        description = "Every host's links, by name.";
      };
    };
}
