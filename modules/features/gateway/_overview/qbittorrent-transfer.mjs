// Read by modules/features/gateway/overview.nix: Valet's `qbittorrent-transfer`, qBittorrent's speeds as Valet shows SABnzbd's, idle too.
const TONE = { firewalled: "warn", disconnected: "bad" };

export default ({ fmt, service }) =>
  service({
    type: "qbittorrent-transfer",
    name: "qBittorrent",
    icon: "download",
    logo: "qbittorrent",
    // its Web UI lets local and whitelisted addresses in without a login
    get: { info: "/api/v2/transfer/info" },
    stats: (d) => {
      const i = d.info ?? {};
      return [
        { label: "Speed", value: fmt.rate(i.dl_info_speed ?? 0) },
        { label: "Up", value: fmt.rate(i.up_info_speed ?? 0) },
        { label: "Session", value: fmt.bytes(i.dl_info_data ?? 0) },
        {
          label: "Connection",
          value: i.connection_status ?? "unknown",
          ...(TONE[i.connection_status] ? { tone: TONE[i.connection_status] } : {}),
        },
      ];
    },
    sample: {
      info: { dl_info_speed: 3145728, up_info_speed: 1024, dl_info_data: 1073741824, connection_status: "connected" },
    },
    expect: { Speed: "3.0 MB/s", Up: "1.0 KB/s", Session: "1.0 GB", Connection: "connected" },
  });
