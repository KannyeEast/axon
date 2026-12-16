# Radarr, Sonarr, Prowlarr and Bazarr at <name>.<domain>: movies, shows, indexers and subtitles; FlareSolverr opens Cloudflare for Prowlarr.
# Reach: tailnet, the gateway's login; their own where the gateway has none.
# In their UIs only: download clients, root folders, Connect, indexers and their FlareSolverr proxy, subtitle sources; backed up.
{ lib, ... }:
{
  flake.modules.nixos.downloads =
    { config, ... }:
    let
      inherit (config.axon)
        hasSecret
        host
        hostsWith
        services
        ;
      media = config.axon.spaces.media.path;
      # order: after Jellyfin and Seerr
      apps = {
        radarr = {
          port = 7878;
          order = 3;
        };
        sonarr = {
          port = 8989;
          order = 4;
        };
        bazarr = {
          port = 6767;
          order = 5;
        };
      };
      # Prowlarr's proxy for indexers behind Cloudflare's browser check
      solver = 8191;
      prowlarr = {
        port = 9696;
        order = 3;
        # every stack's indexers, so with the downloaders
        group = "Downloads";
      };

      # the first line of a log entry in the .NET apps; a stack trace follows it
      logStart = "^\\[(Trace|Debug|Info|Warn|Error|Fatal)\\]";

      settings = name: {
        server =
          let
            inherit (services.${name}) route;
          in
          {
            # their default is every address
            bindaddress = route.address;
            allowedHosts = lib.concatStringsSep "," [
              route.host
              route.address
            ];
          };
        # they insist on a login method
        auth = {
          method = if services.${name}.route.gated then "External" else "Forms";
          required = "DisabledForLocalAddresses";
          # the tailnet's 100.64.0.0/10 counts as local (config.xml only, not the UI)
          trustCgnatIpAddresses = true;
        };
      };

      # without its key in secrets.json, an app keeps the one it made itself
      secret = name: services.${name}.apiKey;
      hasKey = name: hasSecret (secret name);
      keyed = lib.filter hasKey [
        "radarr"
        "sonarr"
        "prowlarr"
        "bazarr"
      ];
      # read over config.xml, as the settings above are
      envFile = name: lib.optional (hasKey name) config.sops.templates."${name}-key.env".path;

      dashboard = name: app: {
        name = lib.toSentenceCase name;
        group = app.group or "Media";
        inherit (app) order;
        icon = "${name}.svg";
        key = true;
      };
      players = lib.attrNames (
        lib.filterAttrs (_: data: data.host.class == "server") (
          removeAttrs (hostsWith "media") [ host.name ]
        )
      );
    in
    lib.mkIf (config.axon.onDisk ? media) {
      # ── service ────────
      services.radarr = {
        enable = true;
        # its default, .config/Radarr inside the state folder, has tmpfiles make .config root's
        dataDir = "/var/lib/radarr";
        group = "media";
        settings = settings "radarr";
        environmentFiles = envFile "radarr";
      };
      services.sonarr = {
        enable = true;
        group = "media";
        settings = settings "sonarr";
        environmentFiles = envFile "sonarr";
      };
      services.bazarr = {
        enable = true;
        group = "media";
        settings = {
          # its default is every address
          general.ip = services.bazarr.route.address;
        }
        // lib.optionalAttrs (hasKey "bazarr") {
          auth.apikey._secret = config.sops.secrets.${secret "bazarr"}.path;
        };
      };
      services.prowlarr = {
        enable = true;
        settings = settings "prowlarr";
        environmentFiles = envFile "prowlarr";
      };
      services.flaresolverr = {
        enable = true;
        port = solver;
      };

      # ── units ────────
      systemd.services = lib.mkMerge [
        (lib.genAttrs [ "radarr" "sonarr" "bazarr" ] (_: {
          # Bazarr writes subtitles into Radarr's and Sonarr's folders; over their modules' 0022
          serviceConfig.UMask = lib.mkForce "0002";
        }))
        # systemd sets it on every start; of the three, only Sonarr's folder is a StateDirectory
        { sonarr.serviceConfig.StateDirectoryMode = "0750"; }
        # its default is every address
        { flaresolverr.environment.HOST = "127.0.0.1"; }
      ];

      # ── secrets ────────
      sops.secrets = lib.listToAttrs (
        map (name: lib.nameValuePair (secret name) { restartUnits = [ "${name}.service" ]; }) keyed
      );
      sops.templates = lib.listToAttrs (
        map (
          name:
          lib.nameValuePair "${name}-key.env" {
            content = "${lib.toUpper name}__AUTH__APIKEY=${config.sops.placeholder.${secret name}}\n";
          }
        ) (lib.remove "bazarr" keyed)
      );

      # ── data ────────
      axon.spaces.media.units = [
        "radarr"
        "sonarr"
        "bazarr"
      ];

      # the library folders; Bazarr writes subtitles into both, and both apps import from downloads
      axon.folders =
        lib.mapAttrs'
          (
            app: dir:
            lib.nameValuePair "${media}/${dir}" {
              user = "root";
              group = "media";
              mode = "2775";
              units = [
                app
                "bazarr"
              ];
            }
          )
          {
            radarr = "movies";
            sonarr = "shows";
          }
        // {
          "${media}/downloads" = {
            user = "root";
            group = "media";
            mode = "2775";
            units = [
              "radarr"
              "sonarr"
            ];
          };
        };

      # Radarr's and Bazarr's folders come from tmpfiles: impermanence sets owner and mode
      axon.persist.state.directories = [
        {
          directory = "/var/lib/bazarr";
          user = "bazarr";
          group = "media";
        }
        {
          directory = "/var/lib/radarr";
          user = "radarr";
          group = "media";
          mode = "0700";
        }
        "/var/lib/sonarr"
        "/var/lib/private/prowlarr"
      ];

      # ── registration ────────
      axon.services =
        lib.mapAttrs (name: app: {
          units = [ name ];
          logStart = lib.mkIf (name != "bazarr") logStart;
          route.port = app.port;
          dashboard = dashboard name app;
          backup.paths = [ "/var/lib/${name}" ];
        }) apps
        // {
          prowlarr = {
            units = [
              "prowlarr"
              "flaresolverr"
            ];
            inherit logStart;
            route.port = prowlarr.port;
            dashboard = dashboard "prowlarr" prowlarr;
            backup.paths = [ "/var/lib/private/prowlarr" ];
          };
        };

      # ── checks ────────
      warnings =
        lib.optional (!lib.elem "media" host.features && players != [ ])
          "hosts/${host.name}/host.toml: Radarr and Sonarr fill this host's media space, but Jellyfin on ${lib.concatStringsSep ", " players} reads its own; list media here, or downloads there";
    };
}
