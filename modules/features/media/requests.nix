# Seerr at requests.<domain>: requests, handed to Radarr (movies) and Sonarr (shows).
# Reach: tailnet, the gateway's login and Seerr's own.
# In its UI only: its links to the arr apps and Jellyfin, users, rules and mail; backed up.
# By hand: its mail settings (axon.mail's login); Radarr's and Sonarr's address, <host>:<port> when on another host; a scoped user's Jellyfin tag `scoped`; Moonbase's and Jellyfin Enhanced's Seerr URL http://127.0.0.1:8098 in Jellyfin.
{ lib, ... }:
{
  flake.modules.nixos.media =
    { config, pkgs, ... }:
    let
      inherit (config.axon)
        cluster
        clusterRoutes
        hasSecret
        host
        reach
        routes
        services
        ;
      inherit (config.axon.services.requests) route;
      port = 5055;
      filter = 8098;
      # its module runs it as a DynamicUser, so its state lives under /var/lib/private
      state = "/var/lib/private/seerr";
      # the workflow reads both from n8n's environment, the filter Jellyfin's
      keys = {
        seerr = services.requests.apiKey;
        jellyfin = services.jellyfin.apiKey;
      };
      missing = lib.filter (secret: !hasSecret secret) (lib.attrValues keys);
      filtered = hasSecret keys.jellyfin;
      # Radarr and Sonarr run where downloads has the media space on a data disk
      arr = lib.filterAttrs (
        _: data:
        lib.elem "downloads" data.host.features
        && lib.any (fs: fs.spaces ? media) (lib.attrValues (removeAttrs data.disk [ "boot" ]))
      ) cluster.hosts;
    in
    lib.mkIf (host.class == "server" && arr != { }) {
      # ── service ────────
      services.seerr = {
        enable = true;
        inherit port;
      };

      # ── units ────────
      systemd.services = {
        seerr = {
          environment = {
            HOST = "127.0.0.1";
            # its default is debug
            LOG_LEVEL = "info";
          };
          # the module waits for /var/lib/seerr, the link; the persisted folder is behind it
          unitConfig.RequiresMountsFor = [ state ];
          # systemd sets the mode on every start; settings.json holds API keys
          serviceConfig.StateDirectoryMode = "0700";
        };
        # Moonbase's Seerr URL; it hides titles from scoped users, which is not access control
        scope-filter = lib.mkIf filtered {
          description = "Seerr for Moonbase, without links to Jellyfin items the person can't see";
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            DynamicUser = true;
            Restart = "on-failure";
            LoadCredential = "jellyfin:${config.sops.secrets.${keys.jellyfin}.path}";
            ExecStart = "${lib.getExe' pkgs.python3 "python3"} ${./_scope-filter.py} ${toString filter} ${route.internal} ${services.jellyfin.route.internal}${
              lib.optionalString (reach ? automation) " ${reach.automation}/webhook/scope-sync"
            }";
          };
        };
      };

      # ── secrets ────────
      sops.secrets = lib.mkIf filtered { ${keys.jellyfin} = { }; };

      # ── data ────────
      axon.persist.state.directories = [ state ];

      # ── contracts ────────
      # Moonbase in Jellyfin calls the filter; Jellyfin's Webhook plugin calls n8n's Scope tags
      axon.contained = lib.mkIf filtered {
        jellyfin.ports = [
          filter
        ]
        ++ lib.optional (reach ? automation) (routes.automation or clusterRoutes.automation).route.port;
      };

      # ── registration ────────
      axon.services.requests = {
        units = [
          "seerr"
        ]
        ++ lib.optional filtered "scope-filter";
        route.port = port;
        dashboard = {
          name = "Seerr";
          order = 2;
          group = "Media";
          icon = "jellyseerr.svg";
          key = true;
        };
        backup.paths = [ state ];
      };

      # ── checks ────────
      warnings =
        lib.optional (missing != [ ])
          "hosts/${host.name}/secrets.json: no ${lib.concatStringsSep ", " missing}, so ${
            lib.optionalString (!filtered) "scope-filter and "
          }Scope tags don't run and Jellyfin users marked scoped see nothing; add them with `just secrets ${host.name}`"
        ++
          lib.optional (!reach ? automation)
            "hosts/${host.name}/host.toml: no automation that this host reaches, so nothing sets scope tags and Jellyfin users marked scoped see nothing; list automation here or on a server behind the gateway";
    };
}
