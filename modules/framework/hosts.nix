# Turns every hosts/<name>/host.toml into nixosConfigurations.<name>, checked against the schema
# pieces of core, its class and its features; its tables become config.axon.<table>.
{
  inputs,
  config,
  lib,
  ...
}:
let
  inherit (lib) mkOption types;

  inherit (config.flake.modules) nixos homeManager;
  inherit (config.axon) features schema clusterSchema;
  classes = lib.attrNames config.axon.classes;

  inherit (config.axon) root;
  hostsDir = root + "/hosts";
  clusterFile = root + "/cluster.toml";

  isHost =
    name: type:
    type == "directory" && !lib.hasPrefix "_" name && lib.pathExists (hostsDir + "/${name}/host.toml");
  # class, features and hardware.quirks are read raw: imports can't depend on config
  raw = lib.optionalAttrs (root != null && lib.pathExists hostsDir) (
    lib.genAttrs (lib.attrNames (lib.filterAttrs isHost (lib.readDir hostsDir))) (
      name: lib.importTOML (hostsDir + "/${name}/host.toml")
    )
  );

  list = lib.concatStringsSep ", ";

  bundles =
    name: data:
    let
      where = "hosts/${name}/host.toml";
      class = data.host.class or (throw "${where}: host.class is required (${list classes})");
      wanted = data.host.features or [ ];

      checkFeature =
        feature:
        let
          meta =
            features.${feature}
              or (throw "${where}: unknown feature '${feature}' (known: ${list (lib.attrNames features)})");
          missing = lib.filter (required: !lib.elem required wanted) meta.requires;
        in
        if !lib.elem class meta.classes then
          throw "${where}: feature '${feature}' runs on ${list meta.classes} hosts, not ${class}"
        else if missing != [ ] then
          throw "${where}: feature '${feature}' requires ${list missing}"
        else
          feature;
    in
    if !lib.elem class classes then
      throw "${where}: class '${class}' is not one of ${list classes}"
    else
      [
        "core"
        class
      ]
      ++ map checkFeature wanted;

  check =
    name: data:
    removeAttrs
      (lib.evalModules {
        modules =
          map (bundle: schema.${bundle}) (lib.filter (bundle: schema ? ${bundle}) (bundles name data))
          ++ [
            {
              _file = hostsDir + "/${name}/host.toml";
              config = data;
            }
            {
              _file = "modules/framework/hosts.nix";
              config.host = {
                inherit name;
                dir = hostsDir + "/${name}";
              };
            }
          ];
      }).config
      [ "_module" ];

  hosts = lib.mapAttrs check raw;

  # an unknown name in a relation is left out, so a cluster can come up one machine at a time
  cluster =
    let
      data = if root != null && lib.pathExists clusterFile then lib.importTOML clusterFile else { };
      checked =
        removeAttrs
          (lib.evalModules {
            modules = [
              clusterSchema
              {
                _file = clusterFile;
                config = data;
              }
            ];
          }).config
          [ "_module" ];
      members = lib.attrNames hosts ++ lib.attrNames checked.external;
      known = name: lib.elem name members;

      mentioned = lib.unique (
        lib.attrNames checked.ssh
        ++ lib.concatLists (lib.attrValues checked.ssh)
        ++ lib.concatLists (lib.attrValues checked.sync)
      );
      strangers = lib.subtractLists members mentioned;

      present = checked // {
        ssh = lib.mapAttrs (_: lib.filter known) (lib.filterAttrs (name: _: known name) checked.ssh);
        sync = lib.mapAttrs (_: lib.filter known) checked.sync;
        inherit hosts;
        # each host's evaluated system, read only through core's cluster views
        nodes = systems;
      };
    in
    if strangers == [ ] then
      present
    else
      lib.warn "cluster.toml: ${list strangers} is neither a host nor listed under [external]; left out until it exists" present;

  quirk =
    name: module:
    inputs.nixos-hardware.nixosModules.${module}
      or (throw "hosts/${name}/host.toml: unknown hardware quirk '${module}' (see nixos-hardware's flake outputs)");

  registry = lib.mapAttrs (_: feature: { inherit (feature) spaces metrics alerts; }) features;

  data =
    name:
    let
      values = hosts.${name} // {
        inherit cluster registry;
      };
    in
    {
      _file = "modules/framework/hosts.nix";
      options.axon = lib.mapAttrs (
        _: _:
        mkOption {
          type = types.raw;
          readOnly = true;
        }
      ) values;
      config.axon = values;
    };

  mkHost =
    name: toml:
    let
      names = bundles name toml;
      # a bundle may have only a nixos half or only a homeManager half
      select = set: map (bundle: set.${bundle}) (lib.filter (bundle: set ? ${bundle}) names);
    in
    inputs.nixpkgs.lib.nixosSystem {
      modules =
        select nixos
        ++ map (quirk name) (toml.hardware.quirks or [ ])
        ++ [
          (data name)
          { home-manager.sharedModules = select homeManager; }
        ];
    };
  systems = lib.mapAttrs mkHost raw;
in
{
  flake.nixosConfigurations = systems;
}
