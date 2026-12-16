# qBittorrent at downloads.<domain>: torrents, locked into the VPN.
# Reach: tailnet, the gateway's login only.
# In its UI only: nothing that lasts; the module rewrites qBittorrent.conf on every start.
{
  flake.modules.nixos.downloads =
    { config, ... }:
    let
      inherit (config.axon) spaces vpn;
      port = 8081;
      state = "/var/lib/qBittorrent";
      # next to the library, so imports are instant
      finished = "${spaces.media.path}/downloads";
    in
    {
      # ── service ────────
      services.qbittorrent = {
        enable = true;
        group = "media";
        webuiPort = port;
        torrentingPort = vpn.network.port;
        serverConfig = {
          LegalNotice.Accepted = true;
          # the remove dialog's "also remove the content files", ticked; its Remember lasts only until a restart
          Preferences.General.DeleteTorrentsFilesAsDefault = true;
          BitTorrent.Session = {
            DefaultSavePath = finished;
            GlobalMaxRatio = 0; # stop as soon as it's done: nothing seeds
            # a series queues up and works through by itself; a torrent without peers blocks nothing
            QueueingSystemEnabled = true;
            IgnoreSlowTorrentsForQueueing = true;
            MaxActiveDownloads = 5;
            MaxActiveTorrents = 5;
            # more connections per torrent find more peers (default 100)
            MaxConnectionsPerTorrent = 500;
            MaxConnections = 2500;
          };
          # no password: only the gateway reaches the UI, and nothing else is in the namespace
          WebUI = {
            AuthSubnetWhitelistEnabled = true;
            AuthSubnetWhitelist = "${vpn.network.subnet}, 127.0.0.1/32";
          };
        };
      };
      users.groups.media = { };

      # ── units ────────
      # group-writable: Radarr and Sonarr import only what they can write (fs.protected_hardlinks)
      systemd.services.qbittorrent.serviceConfig.UMask = "0002";

      # ── data ────────
      axon.spaces.media.units = [ "qbittorrent" ];

      axon.folders.${finished} = {
        user = "root";
        group = "media";
        mode = "2775";
        units = [ "qbittorrent" ];
      };

      # no StateDirectory, and its module's tmpfiles make only subfolders: impermanence makes this one
      axon.persist.state.directories = [
        {
          directory = state;
          user = "qbittorrent";
          group = "media";
          mode = "0750";
        }
      ];

      # ── contracts ────────
      axon.vpn.confined.qbittorrent.ports = [ port ];

      # ── registration ────────
      axon.services.downloads = {
        units = [ "qbittorrent" ];
        route = {
          inherit port;
          inherit (vpn.network) address;
        };
        # the subnet whitelist above lets the start page's card in without a login
        dashboard = {
          name = "qBittorrent";
          order = 1;
          group = "Downloads";
          icon = "qbittorrent.svg";
        };
        backup.paths = [ state ];
      };
    };
}
