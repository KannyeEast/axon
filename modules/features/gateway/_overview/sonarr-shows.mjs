// Read by modules/features/gateway/overview.nix: Valet's `sonarr-shows`, Sonarr's shows by state and its missing episodes.

// a show is missing episodes when Sonarr has fewer files than monitored, aired episodes
const behind = (s) => (s.statistics?.episodeFileCount ?? 0) < (s.statistics?.episodeCount ?? 0);
const incomplete = (d) => (d.series ?? []).filter((s) => s.monitored && behind(s)).length;
const missing = (d) => {
  const n = d.missing?.totalRecords ?? 0;
  return `${n} ${n === 1 ? "episode" : "episodes"} missing`;
};

export default ({ service }) =>
  service({
    type: "sonarr-shows",
    name: "Sonarr",
    icon: "film",
    logo: "sonarr",
    auth: { header: "X-Api-Key" },
    every: "15m",
    get: { series: "/api/v3/series", missing: "/api/v3/wanted/missing?pageSize=1" },
    stats: (d) => {
      const shows = d.series ?? [];
      return [
        { label: "Complete", value: shows.filter((s) => s.status === "ended" && !behind(s)).length },
        {
          label: "Airing",
          value: shows.filter((s) => s.monitored && s.status !== "ended" && s.status !== "deleted" && !behind(s)).length,
        },
        { label: "Incomplete", value: incomplete(d), sub: missing(d), ...(incomplete(d) ? { tone: "warn" } : {}) },
      ];
    },
    headline: (d) => ({
      label: "Incomplete shows",
      value: incomplete(d),
      sub: missing(d),
      ...(incomplete(d) ? { tone: "warn" } : {}),
    }),
    sample: {
      series: [
        { status: "ended", monitored: true, statistics: { episodeFileCount: 10, episodeCount: 10 } },
        { status: "ended", monitored: false, statistics: { episodeFileCount: 5, episodeCount: 5 } },
        { status: "continuing", monitored: true, statistics: { episodeFileCount: 8, episodeCount: 8 } },
        { status: "continuing", monitored: true, statistics: { episodeFileCount: 3, episodeCount: 6 } },
      ],
      missing: { page: 1, pageSize: 1, totalRecords: 3, records: [] },
    },
    expect: { Complete: 2, Airing: 1, Incomplete: 1 },
  });
