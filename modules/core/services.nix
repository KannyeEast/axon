# Contract: axon.services. What a service offers the cluster: the gateway proxies its route from any
# server and shows its tile, backup reads its paths, metrics its units for the log labels. Other
# hosts read it through the cluster views here; consumers must work with an empty set.
{ lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  flake.modules.nixos.core =
    { config, ... }:
    let
      inherit (config.axon)
        cluster
        clusterServices
        domain
        host
        hostsWith
        routed
        services
        ;
      gateway = lib.findFirst (_: true) null (lib.attrNames (hostsWith "gateway"));
      # this host's own config, not its copy in cluster.nodes
      configOf = name: if name == host.name then config else cluster.nodes.${name}.config;
      unique = lib.mapAttrs (
        _:
        lib.filterAttrs (
          _: service: service.route != null && service.route.proxied && !service.route.perHost
        )
      ) clusterServices;
      duplicates = lib.filter (
        name: lib.length (lib.attrNames (lib.filterAttrs (_: routes: routes ? ${name}) unique)) > 1
      ) (lib.attrNames unique.${host.name});
    in
    {
      options.axon.domain = mkOption {
        type = types.str;
        readOnly = true;
        default =
          if cluster.domain != null then
            cluster.domain
          else
            throw "cluster.toml: something on ${host.name} needs a domain; set domain at the top";
        defaultText = "domain in cluster.toml";
        description = "The cluster's domain, for what can't work without one; what can reads axon.cluster.domain and handles null.";
      };

      options.axon.routed = mkOption {
        type = types.bool;
        readOnly = true;
        default = host.class == "server" && gateway != null;
        defaultText = "a server, in a cluster with a gateway";
        description = "The gateway proxies this host's routes; consumers fall back when it doesn't.";
      };

      options.axon.gated = mkOption {
        type = types.bool;
        readOnly = true;
        default = routed && (configOf gateway).axon.sso.provider != null;
        defaultText = "routed, and the gateway's host has a login provider";
        description = "The gateway's login is in effect for this host's routes.";
      };

      options.axon.clusterServices = mkOption {
        type = types.attrsOf (types.attrsOf types.raw);
        readOnly = true;
        default = lib.mapAttrs (name: _: (configOf name).axon.services) cluster.hosts;
        defaultText = "every host's axon.services, by host";
        description = "Every host's services, by host name and service name.";
      };

      options.axon.clusterRoutes = mkOption {
        type = types.attrsOf types.raw;
        readOnly = true;
        default = lib.concatMapAttrs (
          node: entries:
          lib.mapAttrs (_: service: service // { inherit node; }) (
            lib.filterAttrs (_: service: service.route != null && service.route.proxied) entries
          )
        ) clusterServices;
        defaultText = "the entries of axon.clusterServices whose route the gateway proxies";
        description = "Every service the gateway proxies, by name, with node: the host it runs on.";
      };

      options.axon.reach = mkOption {
        type = types.attrsOf types.str;
        readOnly = true;
        default =
          lib.optionalAttrs routed (
            lib.mapAttrs (
              _: service:
              "${if service.route.tls then "https" else "http"}://${service.node}:${toString service.route.port}"
            ) (lib.filterAttrs (_: service: !service.route.perHost) config.axon.clusterRoutes)
          )
          // lib.mapAttrs (_: service: service.route.internal) config.axon.routes;
        defaultText = "route.internal of this host's routes; on a routed host also every other proxied route, at <host>:<port> over the overlay";
        description = "Where this host calls a service by name: on this host its own address, on another server the overlay's relay.";
      };

      options.axon.routes = mkOption {
        type = types.attrsOf types.raw;
        readOnly = true;
        default = lib.filterAttrs (_: service: service.route != null) services;
        defaultText = "the entries of axon.services with a route";
        description = "This host's services that have a route.";
      };

      options.axon.services = mkOption {
        default = { };
        description = "One producer per entry, any number of consumers; consumers must work with an empty set.";
        type = types.attrsOf (
          types.submodule (
            { name, ... }:
            {
              options = {
                route = mkOption {
                  default = null;
                  description = "Publish through the gateway as <name>.<cluster domain>.";
                  type = types.nullOr (
                    types.submodule (route: {
                      options = {
                        port = mkOption {
                          type = types.port;
                          description = "The port the service listens on.";
                        };
                        address = mkOption {
                          type = types.str;
                          default = "127.0.0.1";
                          description = "The address the service listens on.";
                        };
                        host = mkOption {
                          type = types.str;
                          readOnly = true;
                          default = "${name}.${domain}";
                          defaultText = "<name>.<domain>";
                          description = "The name it's published under.";
                        };
                        url = mkOption {
                          type = types.str;
                          readOnly = true;
                          default = "https://${route.config.host}";
                          defaultText = "https://<host>";
                          description = "Where clients reach it, through the gateway.";
                        };
                        name = mkOption {
                          type = types.str;
                          readOnly = true;
                          default = if route.config.proxied then route.config.host else route.config.address;
                          defaultText = "host where proxied, else address";
                          description = "The name the service answers to, for its own settings.";
                        };
                        origin = mkOption {
                          type = types.str;
                          readOnly = true;
                          default = if route.config.proxied then route.config.url else route.config.internal;
                          defaultText = "url where proxied, else internal";
                          description = "Where the service links to itself, for its own settings.";
                        };
                        tls = mkOption {
                          type = types.bool;
                          default = false;
                          description = "The service itself speaks HTTPS, with the gateway's certificate for host.";
                        };
                        internal = mkOption {
                          type = types.str;
                          readOnly = true;
                          default = "${
                            if route.config.tls then "https" else "http"
                          }://${route.config.address}:${toString route.config.port}";
                          defaultText = "http://<address>:<port>, https:// with tls";
                          description = "The service's own address, for callers on this host.";
                        };
                        public = mkOption {
                          type = types.bool;
                          default = false;
                          description = "Also reachable from the internet through the gateway's tunnel, on the tailnet either way; only for services with their own login, as the tunnel bypasses the gate.";
                        };
                        publicPaths = mkOption {
                          type = types.listOf types.str;
                          default = [ ];
                          description = "With public, the path prefixes the tunnel lets through, `*` standing for one path segment; empty for the whole host.";
                        };
                        gate = mkOption {
                          type = types.bool;
                          default = !route.config.public;
                          defaultText = "!public";
                          description = "The gateway's login (oauth2-proxy) in front of the route; false for what can't follow a browser login.";
                        };
                        perHost = mkOption {
                          type = types.bool;
                          default = false;
                          description = "Each host that runs it has its own under the same name, and the gateway proxies only its own host's.";
                        };
                        proxied = mkOption {
                          type = types.bool;
                          readOnly = true;
                          default = routed && (gateway == host.name || !route.config.perHost);
                          defaultText = "routed, and on the gateway's host where perHost";
                          description = "The gateway proxies it.";
                        };
                        gated = mkOption {
                          type = types.bool;
                          readOnly = true;
                          default = route.config.gate && route.config.proxied && config.axon.gated;
                          defaultText = "gate, where proxied and the gateway's login is in effect";
                          description = "The gateway's login is in front of the route.";
                        };
                        health = mkOption {
                          type = types.str;
                          default = "";
                          description = "Path the health checks (the start page's, the monitoring probes) request after internal and url, empty for the root; they don't follow redirects, and a 3xx counts as up.";
                        };
                      };
                    })
                  );
                };

                dashboard = mkOption {
                  default = null;
                  description = "A tile on the gateway's start page, linked to the route.";
                  type = types.nullOr (
                    types.submodule {
                      options = {
                        name = mkOption {
                          type = types.str;
                          description = "The tile's title.";
                        };
                        group = mkOption {
                          type = types.str;
                          description = "The start-page group the tile sits in.";
                        };
                        order = mkOption {
                          type = types.int;
                          default = 100;
                          description = "Position within its group; equal positions go alphabetically.";
                        };
                        icon = mkOption {
                          type = types.str;
                          description = "A name from homarr-labs/dashboard-icons (e.g. jellyfin.svg) or, prefixed sh-, from selfh.st/icons (e.g. sh-immich.svg).";
                        };
                        key = mkOption {
                          type = types.bool;
                          default = false;
                          description = "The start page's card for it needs the service's API key, <name>/api-key in the gateway host's secrets.json.";
                        };
                      };
                    }
                  );
                };

                apiKey = mkOption {
                  type = types.str;
                  readOnly = true;
                  default = "${name}/api-key";
                  defaultText = "<name>/api-key";
                  description = "The name of the service's API key in secrets.json, for whatever on this host calls its API.";
                };

                units = mkOption {
                  type = types.listOf types.str;
                  default = [ ];
                  description = "Its systemd services by name without .service (helpers, timers' jobs, its own Redis and its container's unit included); their logs, a container's own lines too, go under its name.";
                };

                logStart = mkOption {
                  type = types.nullOr types.str;
                  default = null;
                  example = "^\\[(Trace|Debug|Info|Warn|Error|Fatal)\\]";
                  description = "A regular expression for the first line of an entry in its units' logs; the lines after it that don't match, such as a stack trace, join that entry.";
                };

                backup = {
                  paths = mkOption {
                    type = types.listOf types.str;
                    default = [ ];
                    description = "Backed up by the backup feature; empty means not backed up.";
                  };
                  exclude = mkOption {
                    type = types.listOf types.str;
                    default = [ ];
                    description = "Left out of the backup, below paths.";
                  };
                };
              };
            }
          )
        );
      };

      config.assertions = map (name: {
        assertion = false;
        message = "axon.services.${name}: routed on ${
          lib.concatStringsSep ", " (lib.attrNames (lib.filterAttrs (_: routes: routes ? ${name}) unique))
        }; a route's name must be unique in the cluster, so keep its feature on one host";
      }) duplicates;
    };
}
