# The registry: every class and feature, and the host.toml tables each of them owns.
{ config, lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  options.axon = {
    classes = mkOption {
      default = { };
      description = "Main purpose of a host, registered via modules/classes/<name>/class.nix.";
      type = types.attrsOf (
        types.submodule {
          options = {
            description = mkOption {
              type = types.str;
              description = "What it is for, in a line.";
            };
          };
        }
      );
    };

    features = mkOption {
      default = { };
      description = "Opt-in features, registered via modules/features/<name>/feature.nix.";
      type = types.attrsOf (
        types.submodule {
          options = {
            description = mkOption {
              type = types.str;
              description = "What it is for, in a line.";
            };
            classes = mkOption {
              type = types.nonEmptyListOf (types.enum (lib.attrNames config.axon.classes));
              description = "Classes this feature can run on";
            };
            requires = mkOption {
              type = types.listOf types.str;
              default = [ ];
              description = "Features that must also be listed on the host";
            };
            spaces = mkOption {
              type = types.submodule {
                options = lib.genAttrs (lib.attrNames config.axon.classes) (
                  class:
                  mkOption {
                    type = types.listOf types.str;
                    default = [ ];
                    description = "The spaces its modules register on a ${class}.";
                  }
                );
              };
              default = { };
              description = "Per class, the spaces (axon.spaces) its modules register there; install.sh offers them for data disks.";
            };
            metrics = mkOption {
              type = types.attrsOf (
                types.submodule {
                  options = {
                    port = mkOption {
                      type = types.port;
                      description = "The port its exporter answers on.";
                    };
                    space = mkOption {
                      type = types.nullOr types.str;
                      default = null;
                      description = "A space a data disk of the host must hold for the exporter to run there.";
                    };
                  };
                }
              );
              default = { };
              description = "Exporters it runs on a host that also lists metrics, by job name; the host running monitoring scrapes them.";
            };
            alerts = mkOption {
              type = types.listOf types.attrs;
              default = [ ];
              description = "Its Prometheus alert rules, loaded where monitoring runs while a host listing metrics lists the feature.";
            };
          };
        }
      );
    };

    schema = mkOption {
      type = types.attrsOf types.deferredModule;
      default = { };
      description = "Per bundle: the host.toml tables it owns, as module options.";
    };

    clusterSchema = mkOption {
      type = types.deferredModule;
      default = { };
      description = "cluster.toml, as module options.";
    };
  };

  config = {
    # read by install.sh: classes, features, storage profiles, spaces and host.toml's defaults
    flake.axon = {
      inherit (config.axon)
        classes
        coreSpaces
        features
        profiles
        ;
      defaults =
        let
          # a data disk's options exist only under a label; fields without a default stay unread
          schema =
            (lib.evalModules {
              modules = [
                config.axon.schema.core
                {
                  disk.boot = { };
                  disk.data = { };
                }
              ];
            }).config;
        in
        {
          locale = {
            inherit (schema.locale)
              timezone
              language
              keyboard
              variant
              ;
          };
          disk.boot = {
            inherit (schema.disk.boot) swap reserve;
          };
          disk.data = {
            inherit (schema.disk.data) profile;
          };
        };
    };
  };
}
