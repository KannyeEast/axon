// Read by modules/features/gateway/overview.nix: Valet's `loki-logs`, the newest lines a LogQL query matches, as they come.
const UNITS = { m: 6e4, h: 36e5, d: 864e5 };
// no fetch for this long: nobody looks, so the tail closes
const IDLE = 30_000;
const clock = new Intl.DateTimeFormat("en-GB", {
  hour: "2-digit",
  minute: "2-digit",
  second: "2-digit",
  hourCycle: "h23",
});

export default ({ z, defineIntegration }) =>
  defineIntegration({
    type: "loki-logs",
    name: "Loki logs",
    config: z
      .object({
        url: z.string().url(),
        query: z.string().describe("The LogQL stream selector and filters."),
        since: z
          .string()
          .regex(/^\d+[mhd]$/, "a span like 1h")
          .default("1h"),
        limit: z.number().int().positive().default(50).describe("Lines at most, newest first."),
        href: z.string().optional(),
      })
      .strict(),
    create(cfg) {
      const tail = `${cfg.url.replace(/\/$/, "").replace(/^http/, "ws")}/loki/api/v1/tail`;
      const span = Number(cfg.since.slice(0, -1)) * UNITS[cfg.since.at(-1)];
      const source = { name: "Loki", icon: "/api/icon/loki" };
      const nameOf = (s) => s.service_name || s.unit || "unknown";
      // nanosecond stamps of one length compare as text
      const newest = (a, b) => (a.t < b.t ? 1 : a.t > b.t ? -1 : 0);

      // Loki's tail as a ring buffer: opened by a fetch, closed when fetches stop; Loki ends a tail after an hour
      let socket = null;
      let live = false;
      let lines = [];
      let problem = "";
      let ready = Promise.resolve();
      let retryAt = 0;
      let wait = 1_000;
      let idle;
      const connect = () => {
        let done;
        ready = new Promise((r) => (done = r));
        const start = `${Date.now() - span}000000`;
        const ws = new WebSocket(
          `${tail}?${new URLSearchParams({ query: cfg.query, limit: String(cfg.limit), start })}`,
        );
        socket = ws;
        ws.onopen = () => {
          // each tail starts with its own backfill of the last `since`
          lines = [];
          live = true;
          problem = "";
          wait = 1_000;
        };
        ws.onmessage = (e) => {
          try {
            const frame = JSON.parse(e.data);
            const add = (frame.streams ?? []).flatMap((s) =>
              s.values.map(([t, line]) => ({ t, line, name: nameOf(s.stream) })),
            );
            lines = [...add, ...lines].sort(newest).slice(0, cfg.limit);
          } catch (err) {
            problem = `bad frame: ${err.message}`;
          }
          done();
        };
        ws.onerror = (e) => {
          problem = e.message || e.error?.message || "Loki unreachable";
        };
        ws.onclose = (e) => {
          if (e.reason) problem = e.reason;
          live = false;
          if (socket === ws) socket = null;
          // the next fetch reconnects, a failure later each time, up to a minute
          retryAt = Date.now() + wait;
          wait = Math.min(wait * 2, 60_000);
          done();
        };
      };

      return {
        widgets: {
          tail: {
            title: "Logs",
            // the hub asks while a page is open and pushes only a change; a fetch reads the buffer
            interval: 3_000,
            card: "code",
            async fetch() {
              clearTimeout(idle);
              idle = setTimeout(() => socket?.close(1000), IDLE);
              if (!socket && Date.now() >= retryAt) connect();
              // a new tail's backfill, for at most 5 s
              let timer;
              await Promise.race([ready, new Promise((r) => (timer = setTimeout(r, 5_000)))]);
              clearTimeout(timer);

              const base = { title: "Logs", icon: "file", href: cfg.href, source };
              if (!live) base.note = problem ? `${problem}, reconnecting` : "reconnecting";
              if (!lines.length) {
                if (!live) throw new Error(problem || "Loki's tail closed");
                return { ...base, type: "text", text: `Nothing logged in ${cfg.since}` };
              }
              const width = Math.max(0, ...lines.map((l) => l.name.length));
              return {
                ...base,
                type: "code",
                lines: lines.map(
                  (l) => `${clock.format(Number(l.t.slice(0, -6)))} ${l.name.padEnd(width)} ${l.line.split("\n")[0]}`,
                ),
              };
            },
          },
        },
      };
    },
  });
