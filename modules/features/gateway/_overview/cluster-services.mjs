// Read by modules/features/gateway/overview.nix: Valet's `cluster-services`, whether each routed service answers, checked as Valet's `http` does.
import { readFileSync } from "node:fs";

export default ({ z, defineIntegration }) =>
  defineIntegration({
    type: "cluster-services",
    name: "Cluster services",
    config: z
      .object({
        file: z
          .string()
          .describe("The JSON overview.nix writes: a list of { name, group, order, icon, href, check, insecure }."),
        groups: z
          .array(z.string())
          .default([])
          .describe("The groups in this order; the others follow alphabetically."),
        only: z.array(z.string()).optional().describe("Only the services of these groups; every group when left out."),
      })
      .strict(),
    create(cfg, ctx) {
      const rank = (group) => (cfg.groups.includes(group) ? cfg.groups.indexOf(group) : cfg.groups.length);
      const services = JSON.parse(readFileSync(cfg.file, "utf8"))
        .filter((s) => !cfg.only || cfg.only.includes(s.group))
        .sort(
          (a, b) =>
            rank(a.group) - rank(b.group) ||
            a.group.localeCompare(b.group) ||
            a.order - b.order ||
            a.name.localeCompare(b.name),
        );
      const lat = [];
      async function probe(s) {
        const item = { name: s.name, href: s.href, icon: `/api/icon/${s.icon}`, group: s.group };
        const t0 = performance.now();
        try {
          const res = await ctx.http(s.check, { as: "response", timeout: 5000, redirect: "manual", insecure: s.insecure });
          const ok = res.status < 400 || res.status === 401;
          return { ...item, ok, ms: Math.round(performance.now() - t0), ...(ok ? {} : { detail: `HTTP ${res.status}` }) };
        } catch (e) {
          return { ...item, ok: false, detail: e.name === "TimeoutError" ? "timed out" : "unreachable" };
        }
      }
      // a second look before calling anything down, as Valet's http does
      const check = () =>
        Promise.all(
          services.map(async (s) => {
            const r = await probe(s);
            return r.ok ? r : probe(s);
          }),
        );
      return {
        widgets: {
          status: {
            title: "Services",
            interval: 30_000,
            card: "status",
            async fetch() {
              const items = await check();
              const down = items.filter((i) => !i.ok);
              const up = items.filter((i) => i.ok && i.ms != null);
              const avg = up.length ? Math.round(up.reduce((a, i) => a + i.ms, 0) / up.length) : 0;
              lat.push(avg);
              if (lat.length > 40) lat.shift();
              return {
                type: "status",
                title: "Services",
                icon: "pulse",
                items,
                summary: {
                  label: "Services",
                  icon: "pulse",
                  value: `${items.length - down.length}/${items.length}`,
                  tone: down.length ? "bad" : "good",
                  sub: down.length ? `${down.map((d) => d.name).join(", ")} down` : "All up",
                  detail: `${avg} ms avg`,
                  trend: [...lat],
                },
              };
            },
          },
        },
      };
    },
  });
