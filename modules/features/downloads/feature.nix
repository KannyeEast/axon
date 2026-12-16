{
  axon.features.downloads = {
    description = "qBittorrent locked into the VPN and SABnzbd for Usenet; with the media space on a data disk, also the *arr stack to fill the library";
    classes = [ "server" ];
    requires = [ "vpn" ];
    spaces.server = [
      "downloads"
      "media"
    ];
    metrics = {
      sabnzbd.port = 9387;
      sonarr = {
        port = 9707;
        space = "media";
      };
      radarr = {
        port = 9708;
        space = "media";
      };
      prowlarr = {
        port = 9710;
        space = "media";
      };
    };
    alerts = [
      {
        alert = "DownloadsStalled";
        expr = "sabnzbd_queue_length > 0 and sabnzbd_paused == 0 and sabnzbd_speed_bps == 0";
        for = "2h";
        annotations.summary = "{{ $value }} queued, nothing downloading";
      }
      # a hung post-processing or a forgotten pause; a full media space pauses it on purpose (n8n's Media space)
      {
        alert = "DownloadsPaused";
        expr = ''sabnzbd_queue_length > 0 and sabnzbd_paused == 1 unless on(host) ALERTS{alertname="SpaceFull",alertstate="firing",space="media"}'';
        for = "2h";
        annotations.summary = "{{ $value }} queued, paused";
      }
      # the apps' own health checks; updates and upstream notices come with the system
      {
        alert = "ArrUnhealthy";
        expr = ''{__name__=~"(sonarr|radarr|prowlarr)_system_health_issues",type=~"warning|error",source!~"UpdateCheck|ServerSideNotificationService|Indexer.*"} == 1'';
        for = "1h";
        annotations.summary = "{{ $labels.job }}: {{ $labels.message }}";
      }
      # an indexer at its daily API limit fails until the day resets; only longer is an outage
      {
        alert = "ArrUnhealthy";
        expr = ''{__name__=~"(sonarr|radarr|prowlarr)_system_health_issues",type=~"warning|error",source=~"Indexer.*"} == 1'';
        for = "25h";
        annotations.summary = "{{ $labels.job }}: {{ $labels.message }}";
      }
    ];
  };
}
