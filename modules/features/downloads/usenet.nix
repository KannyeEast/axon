# SABnzbd at usenet.<domain>: Usenet downloads, outside the VPN (its provider connection is SSL).
# Reach: tailnet, the gateway's login.
# In its UI only: the provider and its connections, in sabnzbd.ini, backed up.
{ lib, ... }:
{
  flake.modules.nixos.downloads =
    { config, ... }:
    let
      inherit (config.axon)
        hasSecret
        routed
        services
        spaces
        ;
      inherit (config.axon.services.usenet) route;
      port = 8080;
      state = "/var/lib/sabnzbd";
      finished = "${spaces.media.path}/downloads";
      incomplete = "${spaces.downloads.path}/usenet";
      # without it in secrets.json, SABnzbd keeps the key it made itself
      key = services.usenet.apiKey;
      folders = [
        finished
        incomplete
      ];
    in
    {
      # ── service ────────
      services.sabnzbd = {
        enable = true;
        group = "media";
        allowConfigWrite = true;
        settings = {
          misc = {
            inherit port;
            # only the tailnet reaches the UI; SABnzbd checks only the name it's reached by
            host_whitelist = lib.optionalString routed route.host;
            # on loopback, the forwarded address (tailnet, not local to it) adds nothing
            verify_xff_header = false;
            download_dir = incomplete;
            complete_dir = finished;
            # Radarr and Sonarr, in the media group, move and delete what lands here
            permissions = "775";
            api_key = lib.mkIf (hasSecret key) "@api_key@";
            # unset, every article goes straight to disk; new installs default to at most this
            cache_limit = "1G";
            # its web UI's one-time tips message, seen
            notified_new_skin = 2;
          };
          categories = {
            movies = {
              name = "movies";
              dir = "movies";
            };
            tv = {
              name = "tv";
              dir = "tv";
            };
          };
        };
        secretValues = lib.mkIf (hasSecret key) { "@api_key@" = config.sops.secrets.${key}.path; };
      };

      # ── units ────────
      systemd.services.sabnzbd.serviceConfig = {
        # the module forks it (-d); in the foreground it also logs to the journal
        Type = lib.mkForce "simple";
        ExecStart = lib.mkForce "${lib.getExe config.services.sabnzbd.package} -f ${state}/sabnzbd.ini";
        # systemd sets it on every start, over the mode the folder was made with
        StateDirectoryMode = "0750";
        # it unpacks archives from the internet, and the module sets no sandbox
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ReadWritePaths = map (folder: "-${folder}") folders;
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
      };

      # ── secrets ────────
      # read by its preStart, which runs as sabnzbd
      sops.secrets.${key} = lib.mkIf (hasSecret key) {
        owner = config.services.sabnzbd.user;
        restartUnits = [ "sabnzbd.service" ];
      };

      # ── data ────────
      axon.spaces.media.units = [ "sabnzbd" ];
      axon.spaces.downloads.units = [ "sabnzbd" ];

      axon.folders = lib.genAttrs folders (_: {
        user = "root";
        group = "media";
        mode = "2775";
        units = [ "sabnzbd" ];
      });

      axon.persist.state.directories = [ state ];

      # ── registration ────────
      axon.services.usenet = {
        units = [ "sabnzbd" ];
        route = { inherit port; };
        dashboard = {
          name = "SABnzbd";
          order = 2;
          group = "Downloads";
          icon = "sabnzbd.svg";
          key = true;
        };
        backup.paths = [ state ];
      };
    };
}
