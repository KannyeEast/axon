// Read by modules/features/gateway/overview.nix: Valet's `prometheus-chart`, a line chart of up to four PromQL queries.
const RANGE = "24h";
const POINTS = 120;
const UNITS = { s: 1, m: 60, h: 3600, d: 86400 };

// the query's instants, aligned to the step so every query of one refresh asks for the same ones
const frame = (range = RANGE) => {
  const [, n, unit] = /^(\d+)([smhd])$/.exec(range);
  const length = Number(n) * UNITS[unit];
  const step = Math.max(60, Math.round(length / POINTS));
  const end = Math.floor(Date.now() / 1e3 / step) * step;
  return { start: end - Math.floor(length / step) * step, end, step };
};

export default ({ z, fmt, service }) => {
  const number = (v) => v.toLocaleString("en", { maximumFractionDigits: 1 });
  const scale = (o, top) => {
    if (o.format === "percent") return { by: 1, unit: "%", max: 100, show: (v) => fmt.pct(v / 100) };
    if (o.format === "ratio") return { by: 100, unit: "%", max: 100, show: (v) => fmt.pct(v) };
    if (o.format === "bytes" || o.format === "rate") {
      const units = ["B", "KB", "MB", "GB", "TB", "PB"];
      let i = 0;
      while (top >= 1024 ** (i + 1) && i < units.length - 1) i++;
      return {
        by: 1 / 1024 ** i,
        unit: o.format === "rate" ? `${units[i]}/s` : units[i],
        show: o.format === "rate" ? fmt.rate : fmt.bytes,
      };
    }
    return { by: 1, unit: o.unit, show: (v) => (o.unit ? `${number(v)} ${o.unit}` : number(v)) };
  };

  return service({
    type: "prometheus-chart",
    name: "Prometheus chart",
    icon: "chart",
    logo: "prometheus",
    every: "5m",
    options: {
      title: z.string().default("Chart"),
      range: z
        .string()
        .regex(/^\d+[smhd]$/, "a span like 24h or 7d")
        .default(RANGE),
      format: z.enum(["number", "percent", "ratio", "bytes", "rate"]).default("number"),
      unit: z.string().optional(),
      series: z
        .array(z.object({ name: z.string(), query: z.string() }).strict())
        .min(1)
        .max(4),
    },
    get: (o) => {
      const { start, end, step } = frame(o.range);
      return Object.fromEntries(
        o.series.map((s, i) => [
          `s${i}`,
          `/api/v1/query_range?${new URLSearchParams({ query: s.query, start, end, step })}`,
        ]),
      );
    },
    card: (d, o) => {
      // one line per query: a query that returns several series shows its first
      const answers = o.series.map((s, i) => ({
        name: s.name,
        values: new Map(
          (d[`s${i}`]?.data?.result?.[0]?.values ?? [])
            .map(([t, v]) => [t, Number(v)])
            .filter(([, v]) => Number.isFinite(v)),
        ),
      }));
      const instants = [...new Set(answers.flatMap((a) => [...a.values.keys()]))].sort((a, b) => a - b);
      const base = {
        title: o.title,
        icon: "chart",
        href: o.href,
        source: { name: "Prometheus", icon: "/api/icon/prometheus" },
      };
      const lines = answers
        .filter((a) => a.values.size)
        .map((a) => {
          let last = a.values.values().next().value;
          // a missed scrape keeps the value before it
          return { name: a.name, raw: instants.map((t) => (a.values.has(t) ? (last = a.values.get(t)) : last)) };
        });
      if (!lines.length) {
        return {
          ...base,
          type: "text",
          text: `No data in the last ${o.range}`,
          summary: { label: o.title, icon: "chart", value: "–", sub: "No data" },
        };
      }
      const s = scale(o, Math.max(...lines.flatMap((l) => l.raw)));
      const latest = (l) => s.show(l.raw.at(-1));
      return {
        ...base,
        type: "chart",
        unit: s.unit,
        max: s.max,
        // the latest value; without one Valet shows the change since the range's start, which means nothing for a rate
        headline: latest(lines[0]),
        span: `last ${o.range}`,
        from: instants[0] * 1e3,
        to: instants.at(-1) * 1e3,
        series: lines.map((l) => ({ name: l.name, points: l.raw.map((v) => Math.round(v * s.by * 100) / 100) })),
        summary: {
          label: o.title,
          icon: "chart",
          value: latest(lines[0]),
          sub:
            lines.length > 1
              ? lines
                  .slice(1)
                  .map((l) => `${l.name} ${latest(l)}`)
                  .join(" · ")
              : lines[0].name,
          trend: lines[0].raw.slice(-40),
        },
      };
    },
    sample: {
      s0: {
        status: "success",
        data: {
          resultType: "matrix",
          result: [
            {
              metric: {},
              values: [
                [1764000000, "2097152"],
                [1764000600, "3145728"],
              ],
            },
          ],
        },
      },
      s1: {
        status: "success",
        data: {
          resultType: "matrix",
          result: [
            {
              metric: {},
              values: [
                [1764000000, "1048576"],
                [1764000600, "524288"],
              ],
            },
          ],
        },
      },
    },
    sampleOptions: {
      title: "Network",
      range: RANGE,
      format: "rate",
      series: [
        { name: "In", query: "sum(rate(node_network_receive_bytes_total[5m]))" },
        { name: "Out", query: "sum(rate(node_network_transmit_bytes_total[5m]))" },
      ],
    },
  });
};
