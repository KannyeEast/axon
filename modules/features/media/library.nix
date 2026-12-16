# Jellyfin at jellyfin.<domain>: movies and shows from the media space.
# Reach: public, its own login.
# In its UI only: libraries, users, encoding, plugins and their settings, backed up with its state.
# By hand: an admin account only for admin work; everyday accounts stay plain users.
{ lib, ... }:
{
  flake.modules.nixos.media =
    { config, pkgs, ... }:
    let
      inherit (config.axon) host;
      inherit (config.services.jellyfin) cacheDir dataDir user;
    in
    lib.mkIf (host.class == "server") {
      # ── service ────────
      services.jellyfin = {
        enable = true;
        group = "media";
      };
      users.groups.media = { };

      # ── units ────────
      systemd.services.jellyfin.serviceConfig = {
        # scheduled tasks and chatty plugins log their routine at info
        ExecStartPre = [
          # as jellyfin, so the file is its own
          "${lib.getExe' pkgs.coreutils "install"} -D -m 0644 ${
            pkgs.writeText "logging.json" (
              lib.toJSON {
                Serilog.MinimumLevel.Override = lib.genAttrs [
                  "Emby.Server.Implementations.ScheduledTasks.TaskManager"
                  "Jellyfin.Plugin.PlaybackReporting"
                  "Jellyfin.Plugin.JellyfinEnhanced"
                ] (_: "Warning");
              }
            )
          } ${config.services.jellyfin.configDir}/logging.json"
        ];
        # it runs third-party plugins and faces the internet: it writes only its state and the library
        ProtectSystem = lib.mkForce "strict";
        ReadWritePaths = [
          dataDir
          cacheDir
          config.axon.spaces.media.path
        ];
        ProtectHome = true;
      };

      # ── data ────────
      # the library, shared with the downloads feature's apps
      axon.spaces.media = {
        group = "media";
        mode = "2775";
        units = [ "jellyfin" ];
      };

      axon.persist.state.directories =
        map
          (directory: {
            inherit directory;
            user = "jellyfin";
            group = "media";
            mode = "0700";
          })
          [
            "/var/lib/jellyfin"
            # image cache and transcodes; rebuilt after every boot otherwise
            cacheDir
          ];

      # ── contracts ────────
      axon.contained.jellyfin = { inherit user; };

      # ── registration ────────
      axon.services.jellyfin = {
        units = [ "jellyfin" ];
        # its log entries' first line; a stack trace follows it
        logStart = "^\\[\\d{2}:\\d{2}:\\d{2}\\.\\d{3}\\] \\[";
        route = {
          port = 8096;
          public = true;
        };
        dashboard = {
          name = "Jellyfin";
          order = 1;
          group = "Media";
          icon = "jellyfin.svg";
          key = true;
        };
        backup.paths = [ "/var/lib/jellyfin" ];
      };
    };
}
