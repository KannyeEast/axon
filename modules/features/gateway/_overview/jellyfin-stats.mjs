// Read by modules/features/gateway/overview.nix: Valet's `jellyfin-stats`, what plays and what was watched on Jellyfin.
const TICKS = 1e7;
const TOP = 6;
const BOARD = 14;
const RECENT = 16;
const REF = /^([A-Za-z0-9-]{1,64})\/(Primary|Backdrop)(?:\/([A-Za-z0-9]{1,64}))?$/;
const INSTALL = "Install Playback Reporting from Jellyfin's plugin catalog: it records plays from then on.";
const NONE = "No plays recorded yet.";
// 1:02:03, or 2:03 under an hour
const clock = (ticks) => {
  const t = Math.floor(ticks / TICKS);
  const [h, m, sec] = [Math.floor(t / 3600), Math.floor(t / 60) % 60, t % 60];
  const pad = (n) => String(n).padStart(2, "0");
  return h ? `${h}:${pad(m)}:${pad(sec)}` : `${m}:${pad(sec)}`;
};

// Jellyfin answers the plugin's routes with 404 while Playback Reporting isn't installed
class Missing extends Error {}

export default ({ z, fmt, defineIntegration }) =>
  defineIntegration({
    type: "jellyfin-stats",
    name: "Jellyfin stats",
    config: z
      .object({
        url: z.string().url(),
        key: z.string(),
        href: z.string().optional(),
      })
      .strict(),
    create(cfg, ctx) {
      const base = cfg.url.replace(/\/$/, "");
      const web = (cfg.href ?? base).replace(/\/$/, "");
      const auth = { Authorization: `MediaBrowser Token="${cfg.key}"`, Accept: "application/json" };
      const source = { name: "Jellyfin", icon: "/api/icon/jellyfin" };
      const api = (path) => ctx.http(`${base}${path}`, { headers: auth, timeout: 15_000 });

      // its dates are the server's local time; the offset makes it count days as this zone does
      const offset = () => -new Date().getTimezoneOffset() / 60;
      const report = async (path, params = {}) => {
        const q = new URLSearchParams({ ...params, timezoneOffset: String(offset()) });
        const res = await ctx.http(`${base}/user_usage_stats/${path}?${q}`, {
          headers: auth,
          timeout: 30_000,
          as: "response",
        });
        if (res.status === 404) throw new Missing();
        if (!res.ok) throw new Error(`Jellyfin answered ${res.status}`);
        return res.json();
      };
      // the plugin's own SQL; it takes the database's write lock, so only for what no report gives
      const sql = async (query) => {
        const res = await ctx.http(`${base}/user_usage_stats/submit_custom_query`, {
          method: "POST",
          headers: { ...auth, "Content-Type": "application/json" },
          body: JSON.stringify({ CustomQueryString: query, ReplaceUserId: true }),
          timeout: 30_000,
          as: "response",
        });
        if (res.status === 404) throw new Missing();
        if (!res.ok) throw new Error(`Jellyfin answered ${res.status}`);
        const r = await res.json();
        // an SQL error is a 200 with a message and no columns; so is a query without rows
        if (!r.colums?.length && r.message && !/^Query executed, no data returned/.test(r.message))
          throw new Error(
            `Playback Reporting: ${r.message
              .split("<pre>")[0]
              .replace(/<[^>]+>/g, ": ")
              .slice(0, 160)}`,
          );
        const columns = r.colums ?? [];
        return (r.results ?? []).map((row) => Object.fromEntries(columns.map((c, i) => [c, row[i]])));
      };
      const guarded = (title, icon, build) => async () => {
        try {
          return await build();
        } catch (e) {
          if (!(e instanceof Missing)) throw e;
          return {
            type: "text",
            title,
            icon,
            source,
            text: INSTALL,
            summary: { label: title, icon, value: "–", sub: "Needs Playback Reporting" },
          };
        }
      };
      const nothing = (title, icon) => ({
        type: "text",
        title,
        icon,
        source,
        text: NONE,
        summary: { label: title, icon, value: "–", sub: NONE },
      });

      const ref = (id, type, tag) =>
        typeof id === "string" && /^[A-Za-z0-9-]{1,64}$/.test(id)
          ? ctx.image(`${id}/${type}${tag ? `/${tag}` : ""}`)
          : undefined;
      const poster = (i) =>
        (i.Type === "Episode" || i.Type === "Season") && i.SeriesId && i.SeriesPrimaryImageTag
          ? ref(i.SeriesId, "Primary", i.SeriesPrimaryImageTag)
          : i.ImageTags?.Primary
            ? ref(i.Id, "Primary", i.ImageTags.Primary)
            : undefined;
      const backdrop = (i) =>
        i.BackdropImageTags?.[0]
          ? ref(i.Id, "Backdrop", i.BackdropImageTags[0])
          : i.ParentBackdropItemId && i.ParentBackdropImageTags?.[0]
            ? ref(i.ParentBackdropItemId, "Backdrop", i.ParentBackdropImageTags[0])
            : undefined;
      const titleOf = (i) => (i.Type === "Episode" ? (i.SeriesName ?? i.Name) : (i.Name ?? "Untitled"));
      const subtitleOf = (i) =>
        i.Type === "Episode"
          ? [
              i.ParentIndexNumber != null && i.IndexNumber != null
                ? `S${i.ParentIndexNumber} · E${i.IndexNumber}`
                : undefined,
              i.Name,
            ]
              .filter(Boolean)
              .join(" — ")
          : i.ProductionYear
            ? String(i.ProductionYear)
            : undefined;
      const items = async (ids) => (ids.length ? ((await api(`/Items?ids=${ids.join(",")}`))?.Items ?? []) : []);
      // plays per day for every user together, oldest first
      const daily = async (days, filter) => {
        const users = await report("PlayActivity", { days: String(days), filter, dataType: "count" });
        const sums = new Map();
        for (const u of users)
          for (const [day, n] of Object.entries(u.user_usage ?? {}))
            sums.set(day, (sums.get(day) ?? 0) + (Number(n) || 0));
        return [...sums].sort(([a], [b]) => a.localeCompare(b));
      };

      // the year so far as running hours per title, a step a month, or a day while it's younger than three months
      const raceOf = (rows) => {
        const seen = rows.filter((r) => r.title && Number(r.seconds) > 0).sort((a, b) => a.day.localeCompare(b.day));
        if (!seen.length) return;
        const at = (r) => new Date(`${r.day}T00:00`);
        const start = at(seen[0]);
        const monthly = new Set(seen.map((r) => r.day.slice(0, 7))).size >= 3;
        const dayNo = (d) => Math.round(d.getTime() / 864e5);
        const stepOf = (d) => (monthly ? d.getMonth() - start.getMonth() : dayNo(d) - dayNo(start));
        const n = stepOf(at(seen.at(-1))) + 1;
        const steps = Array.from({ length: n }, (_, i) =>
          monthly
            ? fmt.month(new Date(start.getFullYear(), start.getMonth() + i), { short: true })
            : fmt.day(new Date(start.getFullYear(), start.getMonth(), start.getDate() + i), { year: false }),
        );
        const titles = new Map();
        for (const r of seen) {
          const e = titles.get(r.title) ?? { title: r.title, item: r.item, sums: Array(n).fill(0) };
          e.sums[stepOf(at(r))] += Number(r.seconds) / 3600;
          titles.set(r.title, e);
        }
        const all = [...titles.values()].map((e) => {
          let run = 0;
          return { ...e, points: e.sums.map((s) => Math.round((run += s) * 10) / 10) };
        });
        const board = new Set(
          steps.flatMap((_, i) =>
            [...all]
              .sort((a, b) => b.points[i] - a.points[i])
              .slice(0, TOP)
              .filter((e) => e.points[i] > 0),
          ),
        );
        const list = [...board].sort((a, b) => b.points[n - 1] - a.points[n - 1]).slice(0, BOARD);
        return n < 3 || list.length < 3 ? undefined : { steps, list };
      };

      const playing = async () =>
        ((await api("/Sessions?activeWithinSeconds=960")) ?? []).filter((s) => s?.NowPlayingItem);
      const nowItem = (s) => {
        const i = s.NowPlayingItem;
        const paused = Boolean(s.PlayState?.IsPaused);
        const run = Number(i.RunTimeTicks) || 0;
        // clients report every ~10 s; a playing stream has moved on since, by at most a minute
        const since = Date.now() - Date.parse(s.LastPlaybackCheckIn);
        const at = Math.min(
          run || Infinity,
          (Number(s.PlayState?.PositionTicks) || 0) + (paused || !(since > 0) ? 0 : Math.min(since, 60_000) * 1e4),
        );
        const height = Number(s.TranscodingInfo?.Height ?? i.Height) || 0;
        const method = { DirectPlay: "Direct Play", DirectStream: "Direct Stream", Transcode: "Transcode" }[
          s.PlayState?.PlayMethod
        ];
        const tags = [paused ? "Paused" : undefined, height >= 2000 ? "4K" : height ? `${height}p` : undefined, method].filter(
          Boolean,
        );
        return {
          title: titleOf(i),
          subtitle: subtitleOf(i),
          image: poster(i),
          backdrop: backdrop(i),
          pct: run ? Math.min(1, Math.max(0, at / run)) : undefined,
          state: paused ? "paused" : "playing",
          user: s.UserName,
          device: s.DeviceName ?? s.Client,
          tags: tags.length ? tags : undefined,
          remaining: run ? `${clock(at)} / ${clock(run)}` : undefined,
        };
      };
      // when nothing plays: what played last, or Jellyfin's newest when the plugin can't say; each query takes the
      // plugin's write lock, so the rows are asked for hourly and only the "ago" is worked out on every fetch
      let played;
      const lastPlayed = async () => {
        if (!played || Date.now() - played.at > 3_600_000) {
          // a missing plugin is asked again only after the hour too
          played = { at: Date.now(), pairs: [] };
          const rows = await sql(
            "SELECT ItemId, MAX(UserId) AS UserId, MAX(DateCreated) AS DateCreated FROM PlaybackActivity WHERE ItemType IN ('Episode', 'Movie') AND UserId NOT IN (SELECT UserId FROM UserList) GROUP BY ItemId ORDER BY DateCreated DESC LIMIT 3",
          );
          const hits = await items([...new Set(rows.map((r) => r.ItemId))]);
          const pairs = rows
            .map((r) => ({
              r,
              i: hits.find((i) => String(i.Id).replace(/-/g, "") === String(r.ItemId).replace(/-/g, "")),
            }))
            .filter((x) => x.i);
          played = { at: Date.now(), pairs };
        }
        return played.pairs.map(({ r, i }) => ({
          title: titleOf(i),
          subtitle: subtitleOf(i),
          image: poster(i),
          backdrop: backdrop(i),
          icon: "clock",
          user: r.UserName,
          remaining: `Played ${fmt.ago(new Date(r.DateCreated.replace(" ", "T").slice(0, 19)))}`,
        }));
      };
      // hourly too: the now widget asks every second
      let added;
      const newest = async () => {
        if (!added || Date.now() - added.at > 3_600_000) {
          const users = (await api("/Users")) ?? [];
          const admin = users.find((u) => u?.Policy?.IsAdministrator && !u?.Policy?.IsDisabled) ?? users[0];
          const list = admin
            ? ((await api(`/Items/Latest?userId=${admin.Id}&Limit=3&IncludeItemTypes=Movie,Episode&Fields=DateCreated`)) ??
              [])
            : [];
          // only an answer is kept: a Jellyfin that didn't answer is asked again on the next fetch
          added = { at: Date.now(), list };
        }
        return added.list.map((i) => ({
          title: titleOf(i),
          subtitle: subtitleOf(i),
          image: poster(i),
          backdrop: backdrop(i),
          icon: "film",
          remaining: i.DateCreated ? `Added ${fmt.ago(i.DateCreated)}` : undefined,
        }));
      };
      const quiet = async () => {
        const last = await lastPlayed().catch(() => []);
        const list = last.length ? last : await newest();
        const title = last.length ? "Last played" : "Recently added";
        const card = list.length
          ? {
              type: "media",
              title,
              icon: "play",
              href: web,
              source,
              items: list,
              summary: { label: "Jellyfin", icon: "play", value: "Idle", sub: list[0].title, image: list[0].image },
            }
          : {
              type: "text",
              title: "Now playing",
              icon: "play",
              href: web,
              source,
              text: "Nothing playing",
              summary: { label: "Jellyfin", icon: "play", value: "Idle", sub: "Nothing playing" },
            };
        return card;
      };

      return {
        widgets: {
          // the counts as equal rows, not one headline: Valet's own library card charts only the first
          library: {
            title: "Your library",
            interval: 3_600_000,
            card: "list",
            async fetch() {
              const c = (await api("/Items/Counts")) ?? {};
              const count = (k) => Number(c[k] ?? 0);
              const n = (k) => count(k).toLocaleString("en");
              const items = [
                { title: "Movies", meta: n("MovieCount") },
                { title: "Shows", meta: n("SeriesCount") },
                { title: "Episodes", meta: n("EpisodeCount") },
              ];
              return {
                type: "list",
                title: "Your library",
                icon: "film",
                href: web,
                source,
                items,
                summary: {
                  label: "Library",
                  icon: "film",
                  value: (count("MovieCount") + count("SeriesCount")).toLocaleString("en"),
                  sub: `${n("MovieCount")} movies · ${n("SeriesCount")} shows`,
                },
              };
            },
          },
          // Jellyfin's own "latest" groups the newest 16 items, so a few busy shows leave 4 posters; grouped here instead
          recent: {
            title: "Recently added",
            interval: 300_000,
            card: "shelf",
            async fetch() {
              const list =
                (
                  await api(
                    "/Items?Recursive=true&SortBy=DateCreated&SortOrder=Descending&IncludeItemTypes=Movie,Episode&Limit=300&Fields=DateCreated",
                  )
                )?.Items ?? [];
              const groups = new Map();
              for (const i of list) {
                const key = i.Type === "Episode" && i.SeriesId ? i.SeriesId : i.Id;
                if (groups.has(key)) groups.get(key).n++;
                else if (groups.size < RECENT) groups.set(key, { i, n: 1 });
              }
              const shelf = [...groups].map(([id, { i, n }]) => ({
                id,
                title: titleOf(i),
                subtitle: n > 1 ? `${n} episodes` : subtitleOf(i),
                image: poster(i),
                backdrop: backdrop(i),
                href: `${web}/web/#/details?id=${id}`,
                badge: i.DateCreated ? fmt.relativeDay(i.DateCreated).replace("Tonight", "Today") : undefined,
              }));
              return {
                type: "shelf",
                title: "Recently added",
                icon: "film",
                href: web,
                source,
                aspect: "poster",
                layout: "focus",
                items: shelf,
                empty: "Nothing added yet",
                ...(shelf[0]
                  ? {
                      summary: {
                        label: "Recently added",
                        icon: "film",
                        value: shelf[0].title,
                        sub: shelf[0].badge,
                        image: shelf[0].backdrop ?? shelf[0].image,
                      },
                    }
                  : {}),
              };
            },
          },
          now: {
            title: "Now playing",
            // the position ticks by the second; one /Sessions call each, local
            interval: 1_000,
            card: "media",
            async fetch() {
              const now = await playing();
              if (!now.length) return quiet();
              played = undefined;
              const list = now.map(nowItem);
              const first = list.find((i) => i.state !== "paused") ?? list[0];
              const count = `${now.length} stream${now.length > 1 ? "s" : ""}`;
              return {
                type: "media",
                title: "Now playing",
                icon: "play",
                href: web,
                source,
                items: list,
                note: now.length > 1 ? count : undefined,
                summary: {
                  label: "Jellyfin",
                  icon: "play",
                  value: count,
                  sub: [...new Set(now.map((s) => s.UserName))].join(", "),
                  image: first.image,
                },
                activity: {
                  title: first.title,
                  subtitle: [first.user, first.device].filter(Boolean).join(" · "),
                  image: first.image,
                  icon: "play",
                  pct: first.pct,
                  trailing: first.state === "paused" ? "Paused" : first.remaining,
                  paused: first.state === "paused",
                },
              };
            },
          },
          plays: {
            title: "Plays",
            interval: 3_600_000,
            card: "chart",
            fetch: guarded("Plays", "chart", async () => {
              const [tv, movies] = await Promise.all([daily(30, "Episode"), daily(30, "Movie")]);
              const total = [...tv, ...movies].reduce((n, [, v]) => n + v, 0);
              const watched = { label: "Watched", icon: "chart", value: String(total), sub: "plays in 30 days" };
              if (!total) return { ...nothing("Plays", "chart"), summary: watched };
              const days = tv.map(([day]) => day);
              const on = (rows) => {
                const m = new Map(rows);
                return days.map((d) => m.get(d) ?? 0);
              };
              const [shows, films] = [on(tv), on(movies)];
              return {
                type: "chart",
                style: "stream",
                title: "Plays",
                icon: "chart",
                href: web,
                source,
                span: "last 30 days",
                headline: `${total} play${total === 1 ? "" : "s"}`,
                labels: days,
                series: [
                  { name: "TV", points: shows },
                  { name: "Movies", points: films },
                ].filter((s) => s.points.some((n) => n > 0)),
                summary: { ...watched, trend: shows.map((n, i) => n + films[i]) },
              };
            }),
          },
          hours: {
            title: "When you watch",
            interval: 6 * 3_600_000,
            card: "chart",
            fetch: guarded("When you watch", "clock", async () => {
              // seconds by weekday and hour ("0-21"), each play spread over the hours it ran
              const byHour = async (filter) => {
                const r = await report("HourlyReport", { days: "90", filter });
                const sums = Array(24).fill(0);
                for (const [key, seconds] of Object.entries(r ?? {}))
                  sums[Number(key.split("-")[1])] += Number(seconds) || 0;
                return sums.map((s) => Math.round((s / 3600) * 10) / 10);
              };
              const [tv, movies] = await Promise.all([byHour("Episode"), byHour("Movie")]);
              const all = tv.map((h, i) => h + movies[i]);
              const total = all.reduce((n, h) => n + h, 0);
              if (!total) return nothing("When you watch", "clock");
              const hour = (i) => `${String(i).padStart(2, "0")}:00`;
              const busiest = hour(all.indexOf(Math.max(...all)));
              return {
                type: "chart",
                style: "bars",
                title: "When you watch",
                icon: "clock",
                href: web,
                source,
                span: "last 90 days",
                headline: `${Math.round(total)} h`,
                unit: "h",
                labels: all.map((_, i) => hour(i)),
                series: [
                  { name: "TV", points: tv },
                  { name: "Movies", points: movies },
                ].filter((s) => s.points.some((n) => n > 0)),
                summary: { label: "When you watch", icon: "clock", value: busiest, sub: "busiest hour" },
              };
            }),
          },
          race: {
            title: "The year so far",
            interval: 6 * 3_600_000,
            card: "race",
            fetch: guarded("The year so far", "film", async () => {
              const year = new Date().getFullYear();
              const rows = await sql(
                `SELECT CASE WHEN ItemType = 'Episode' THEN substr(ItemName, 1, instr(ItemName, ' - ') - 1) ELSE ItemName END AS title, substr(DateCreated, 1, 10) AS day, SUM(PlayDuration) AS seconds, MAX(ItemId) AS item FROM PlaybackActivity WHERE DateCreated >= '${year}-01-01' AND ItemType IN ('Episode', 'Movie') AND UserId NOT IN (SELECT UserId FROM UserList) GROUP BY title, day`,
              );
              const race = raceOf(rows);
              if (!race) return nothing("The year so far", "film");
              const hits = await items([...new Set(race.list.map((e) => e.item).filter(Boolean))]).catch(() => []);
              const image = (id) => {
                const i = hits.find((x) => String(x.Id).replace(/-/g, "") === String(id).replace(/-/g, ""));
                return i ? poster(i) : undefined;
              };
              const lead = race.list[0];
              return {
                type: "race",
                title: "The year so far",
                icon: "film",
                href: web,
                source,
                steps: race.steps,
                unit: "h",
                span: `Hours watched in ${year}`,
                items: race.list.map((e) => ({ title: e.title, image: image(e.item), points: e.points })),
                summary: {
                  label: "The year so far",
                  value: lead.title,
                  sub: `${Math.round(lead.points.at(-1))} h`,
                  image: image(lead.item),
                },
              };
            }),
          },
          viewing: {
            title: "Viewing",
            interval: 6 * 3_600_000,
            card: "heatmap",
            fetch: guarded("Viewing", "calendar", async () => {
              const days = await daily(365, "Episode,Movie");
              const total = days.reduce((n, [, v]) => n + v, 0);
              if (!total) return nothing("Viewing", "calendar");
              return {
                type: "heatmap",
                title: "Viewing",
                icon: "calendar",
                href: web,
                source,
                from: days[0][0],
                days: days.map(([, n]) => n),
                unit: "play",
                span: "last 12 months",
                summary: { label: "Viewing", icon: "calendar", value: String(total), sub: "plays in 12 months" },
              };
            }),
          },
        },
        image(r) {
          const m = REF.exec(r);
          if (!m) throw new Error("bad image ref");
          const [, id, type, tag] = m;
          const q = new URLSearchParams({
            maxWidth: type === "Primary" ? "480" : "1280",
            quality: "85",
            ...(tag ? { tag } : {}),
          });
          return ctx.http(`${base}/Items/${encodeURIComponent(id)}/Images/${type}?${q}`, {
            as: "response",
            headers: auth,
            timeout: 15_000,
          });
        },
      };
    },
  });
