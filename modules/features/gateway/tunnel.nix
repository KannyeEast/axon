# Cloudflare Tunnel for public routes: the host dials out, so no router port opens and its IP hides.
# By hand: `cloudflared tunnel create`; its id into [gateway], its credentials as cloudflare/tunnel.
{ lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  axon.schema.gateway = {
    options.gateway.tunnel = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Cloudflare Tunnel id for public services; null keeps them off the internet.";
    };
  };

  flake.modules.nixos.gateway =
    { config, ... }:
    let
      inherit (config.axon)
        clusterRoutes
        gateway
        host
        reach
        ;
      public = lib.filterAttrs (_: service: service.route.public) clusterRoutes;
      segment = "[^/.][^/]*";
      # cloudflared matches the decoded path before anyone resolves `.` and `..`, so the rest of a
      # path may hold no such segment; else /s/x/../../login would pass and reach the login
      rest = "(?:/|\\.?${segment}|\\.\\.[^/]+)*";
      prefix = path: lib.concatMapStringsSep segment lib.escapeRegex (lib.splitString "*" path);
      pattern = paths: "^(?:/index\\.php)?(?:${lib.concatMapStringsSep "|" prefix paths})${rest}$";
    in
    {
      # ── service ────────
      services.cloudflared = lib.mkIf (gateway.tunnel != null && public != { }) {
        enable = true;
        tunnels.${gateway.tunnel} = {
          credentialsFile = config.sops.secrets."cloudflare/tunnel".path;
          default = "http_status:404";
          ingress = lib.mapAttrs' (
            name: service:
            lib.nameValuePair service.route.host {
              service = reach.${name};
              path = lib.mkIf (service.route.publicPaths != [ ]) (pattern service.route.publicPaths);
              originRequest.originServerName = lib.mkIf service.route.tls service.route.host;
            }
          ) public;
        };
      };

      # ── secrets ────────
      sops.secrets."cloudflare/tunnel" = lib.mkIf (gateway.tunnel != null) { };

      # ── checks ────────
      warnings =
        lib.optional (public != { } && gateway.tunnel == null)
          "hosts/${host.name}/host.toml: ${lib.concatStringsSep ", " (lib.attrNames public)} would be public, but [gateway] has no tunnel yet";
    };
}
