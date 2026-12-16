// Read by modules/features/gateway/overview.nix: Valet's `gamevault-playtime` and `gamevault-recent`, GameVault's hours played and newest games.

const RECENT = 10;
const source = { name: "GameVault", icon: "/api/icon/gamevault" };

// every user's progress together
const played = (d) => {
  const all = (d.progresses?.data ?? []).filter((p) => Number(p.minutes_played) > 0);
  const minutes = all.reduce((n, p) => n + Number(p.minutes_played), 0);
  const games = new Set(all.filter((p) => p.game).map((p) => p.game.id)).size;
  return { hours: Math.round(minutes / 60), sub: `${games} ${games === 1 ? "game" : "games"} played` };
};

// the provider's image, which the browser loads without a key; a cover uploaded by hand has none
const cover = (g) => {
  const url = g.metadata?.cover?.source_url;
  return typeof url === "string" && url.startsWith("https://") ? url : undefined;
};

export default ({ service, fmt }) => [
  service({
    type: "gamevault-playtime",
    name: "GameVault",
    icon: "clock",
    logo: "gamevault",
    auth: { header: "X-Api-Key" },
    every: "5m",
    // -1 lifts the default limit of 100
    get: { progresses: "/api/progresses?limit=-1" },
    stats: (d) => [{ label: "Playtime", value: played(d).hours, unit: " h", sub: played(d).sub }],
    headline: (d) => ({ label: "Playtime", value: `${played(d).hours.toLocaleString("en")} h`, sub: played(d).sub }),
    sample: {
      progresses: {
        data: [
          { id: 1, minutes_played: 600, state: "PLAYING", game: { id: 1, title: "Hades" }, user: { id: 1 } },
          { id: 2, minutes_played: 150, state: "FINISHED", game: { id: 2, title: "Celeste" }, user: { id: 1 } },
          { id: 3, minutes_played: 90, state: "PLAYING", game: { id: 1, title: "Hades" }, user: { id: 2 } },
          { id: 4, minutes_played: 0, state: "UNPLAYED", game: { id: 3, title: "Tunic" }, user: { id: 2 } },
          { id: 5, minutes_played: 60, state: "PLAYING", game: null, user: { id: 2 } },
        ],
        meta: { itemsPerPage: 5, totalItems: 5, currentPage: 1, totalPages: 1 },
        links: {},
      },
    },
    expect: { Playtime: 15 },
  }),
  service({
    type: "gamevault-recent",
    name: "GameVault",
    icon: "game",
    logo: "gamevault",
    auth: { header: "X-Api-Key" },
    every: "5m",
    about: "The newest games in GameVault's library.",
    get: { games: `/api/games?sortBy=created_at:DESC&limit=${RECENT}` },
    card: (d, o) => {
      const items = (d.games?.data ?? []).map((g) => {
        const released = g.metadata?.release_date ?? g.release_date;
        return {
          id: String(g.id),
          title: g.metadata?.title ?? g.title ?? "Untitled",
          subtitle: released ? String(new Date(released).getFullYear()) : undefined,
          image: cover(g),
          badge: g.created_at ? fmt.relativeDay(g.created_at).replace("Tonight", "Today") : undefined,
        };
      });
      return {
        type: "shelf",
        title: "Recently added",
        icon: "game",
        href: o.href ?? o.url,
        source,
        aspect: "poster",
        items,
        empty: "No games yet",
        summary: items[0]
          ? { label: "Recently added", icon: "game", value: items[0].title, sub: items[0].badge, image: items[0].image }
          : { label: "Recently added", icon: "game", value: "–", sub: "No games yet" },
      };
    },
    sample: {
      games: {
        data: [
          {
            id: 7,
            title: "Hades",
            created_at: "2026-12-05T18:00:00.000Z",
            metadata: {
              title: "Hades",
              release_date: "2020-09-17T00:00:00.000Z",
              cover: { source_url: "https://images.igdb.com/igdb/image/upload/t_cover_big_2x/co1x7d.jpg" },
            },
          },
          {
            id: 6,
            title: "Old Game (1998)",
            created_at: "2026-12-01T10:00:00.000Z",
            metadata: {
              title: "Old Game",
              release_date: "1998-03-01T00:00:00.000Z",
              cover: { source_url: null, file_path: "/media/cover.jpg" },
            },
          },
          {
            id: 5,
            title: "Unmatched",
            created_at: "2026-11-20T10:00:00.000Z",
            release_date: "2019-01-01T00:00:00.000Z",
            metadata: null,
          },
        ],
        meta: { itemsPerPage: 10, totalItems: 3, currentPage: 1, totalPages: 1 },
        links: {},
      },
    },
    expect: { Hades: "2020", "Old Game": "1998", Unmatched: "2019" },
  }),
];
