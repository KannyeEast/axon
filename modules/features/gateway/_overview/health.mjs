// Read by modules/features/gateway/overview.nix: Valet's `health`, the cluster's problems from Prometheus and Alertmanager.
const UNITS = { m: 6e4, h: 36e5, d: 864e5 };
const ms = (span) => Number(span.slice(0, -1)) * UNITS[span.at(-1)];
// these have a row of their own, so the Alerts row leaves them out
const OWN = new Set(["DiskFull", "SpaceFull", "UnitFailed"]);
const ORDER = { bad: 0, warn: 1 };

export default ({ z, fmt, defineIntegration }) =>
  defineIntegration({
    type: "health",
    name: "Health",
    config: z
      .object({
        prometheus: z.string().url(),
        alertmanager: z.string().url().optional(),
        href: z.string().optional(),
        backupWarn: z
          .string()
          .regex(/^\d+[mhd]$/, "a span like 22h")
          .default("25h")
          .describe("How old a backup's last run may be before it shows amber; a daily job plus an hour's margin."),
        backups: z
          .string()
          .default("(?:postgresqlBackup|backup)-(.+)")
          .describe("The backup timers by name, without .timer; the first group names the job."),
        storage: z
          .record(
            z.string().regex(/^[a-z0-9-]+$/, "a name like media"),
            z
              .object({
                spaces: z.string().optional().describe("The spaces the card lists, a regex."),
                mounts: z.string().optional().describe("The mountpoints the card lists, a regex."),
              })
              .strict(),
          )
          .default({})
          .describe("Storage cards by name, each the widget storage-<name>."),
        names: z
          .record(z.string(), z.string())
          .default({})
          .describe("Display names on the storage cards, by space or mountpoint."),
      })
      .strict(),
    create(cfg, ctx) {
      const prometheus = cfg.prometheus.replace(/\/$/, "");
      const source = { name: "Prometheus", icon: "/api/icon/prometheus" };
      const query = async (expr) => {
        const r = await ctx.http(`${prometheus}/api/v1/query?${new URLSearchParams({ query: expr })}`);
        if (r?.status !== "success") throw new Error(r?.error ?? "Prometheus error");
        return r.data.result.map((x) => ({ labels: x.metric, value: Number(x.value[1]) }));
      };
      const manyHosts = (rows) => new Set(rows.map((r) => r.labels.host)).size > 1;

      // firing alerts: Alertmanager's view (silences and inhibitions applied), else what Prometheus fires
      let alerting;
      const alerts = () => {
        if (alerting && Date.now() - alerting.at < 30_000) return alerting.p;
        const fromPrometheus = () =>
          query('ALERTS{alertstate="firing"}').then((rows) => ({
            via: "Prometheus",
            list: rows.map((r) => ({ labels: r.labels, summary: r.labels.alertname })),
          }));
        const p = cfg.alertmanager
          ? ctx
              .http(`${cfg.alertmanager.replace(/\/$/, "")}/api/v2/alerts?active=true&silenced=false&inhibited=false`)
              .then((list) => ({
                via: "Alertmanager",
                list: list.map((a) => ({ labels: a.labels, summary: a.annotations?.summary })),
              }))
              .catch(() => fromPrometheus().then((r) => ({ ...r, via: "Prometheus (Alertmanager unreachable)" })))
          : fromPrometheus();
        alerting = { at: Date.now(), p };
        p.catch(() => (alerting = undefined));
        return p;
      };

      const disks = async () => {
        const [avail, size] = await Promise.all([
          query('node_filesystem_avail_bytes{fstype!~"tmpfs|vfat"}'),
          query('node_filesystem_size_bytes{fstype!~"tmpfs|vfat"}'),
        ]);
        const many = manyHosts(size);
        return size
          .filter((s) => s.value > 0)
          .map((s) => {
            const free =
              avail.find((a) => a.labels.host === s.labels.host && a.labels.mountpoint === s.labels.mountpoint)
                ?.value ?? 0;
            return {
              kind: "disk",
              host: s.labels.host,
              key: s.labels.mountpoint,
              name: many ? `${s.labels.mountpoint} on ${s.labels.host}` : s.labels.mountpoint,
              size: s.value,
              used: s.value - free,
              free,
            };
          });
      };
      const spaces = async () => {
        const [used, limit] = await Promise.all([query("axon_space_used_bytes"), query("axon_space_limit_bytes")]);
        const many = manyHosts(limit);
        return limit
          .filter((l) => l.value > 0)
          .map((l) => {
            const u =
              used.find((x) => x.labels.host === l.labels.host && x.labels.space === l.labels.space)?.value ?? 0;
            return {
              kind: "space",
              host: l.labels.host,
              key: l.labels.space,
              name: many ? `${l.labels.space} on ${l.labels.host}` : l.labels.space,
              size: l.value,
              used: u,
              free: l.value - u,
            };
          });
      };
      // a disk or space is a problem exactly while its alert fires
      const full = (fill, firing) =>
        firing.some((a) =>
          fill.kind === "disk"
            ? a.labels.alertname === "DiskFull" &&
              a.labels.mountpoint === fill.key &&
              (!a.labels.host || a.labels.host === fill.host)
            : a.labels.alertname === "SpaceFull" &&
              a.labels.space === fill.key &&
              (!a.labels.host || a.labels.host === fill.host),
        );
      const share = (f) => f.used / f.size;
      const percent = (f) => `${Math.round(share(f) * 100)}%`;

      const backupJobs = async () => {
        const [timers, failed] = await Promise.all([
          query(`node_systemd_timer_last_trigger_seconds{name=~"(${cfg.backups})[.]timer"}`),
          query(`node_systemd_unit_state{state="failed",name=~"(${cfg.backups})[.]service"} == 1`),
        ]);
        const named = new RegExp(`^(?:${cfg.backups})\\.timer$`);
        return timers.map((t) => {
          const unit = t.labels.name.replace(/\.timer$/, ".service");
          return {
            name: named.exec(t.labels.name)?.[1] ?? t.labels.name.replace(/\.timer$/, ""),
            unit,
            lastRun: t.value > 0 ? t.value * 1e3 : undefined,
            failed: failed.some((f) => f.labels.name === unit && f.labels.host === t.labels.host),
          };
        });
      };

      const rowsOf = async () => {
        const [firing, fills, jobs, targets, units] = await Promise.allSettled([
          alerts(),
          Promise.all([disks(), spaces()]).then(([d, s]) => [...d, ...s]),
          backupJobs(),
          query("up"),
          query('node_systemd_unit_state{state="failed"} == 1'),
        ]);
        const rows = [];
        const got = (r) => (r.status === "fulfilled" ? r.value : undefined);
        const fired = got(firing)?.list ?? [];

        const known = got(fills) ?? [];
        const problems = fired
          .filter((a) => a.labels.alertname === "DiskFull" || a.labels.alertname === "SpaceFull")
          .map((a) => ({ alert: a, fill: known.find((f) => full(f, [a])) }))
          .sort((a, b) => (b.fill ? share(b.fill) : 1) - (a.fill ? share(a.fill) : 1));
        for (const { alert, fill } of problems)
          rows.push(
            fill
              ? {
                  title: `${fill.name} ${percent(fill)} full`,
                  subtitle: `${fmt.bytes(fill.free)} free of ${fmt.bytes(fill.size)}`,
                  meta: percent(fill),
                  dot: "bad",
                  tone: "bad",
                }
              : {
                  title: alert.labels.mountpoint ?? alert.labels.space ?? alert.labels.alertname,
                  subtitle: alert.summary ?? alert.labels.alertname,
                  meta: "full",
                  dot: "bad",
                  tone: "bad",
                },
          );
        const fullest = known.filter((f) => f.kind === "disk").sort((a, b) => share(b) - share(a))[0];
        if (!problems.length && fullest)
          rows.push({
            title: "Fullest disk",
            subtitle: `${fullest.name} · ${fmt.bytes(fullest.free)} free of ${fmt.bytes(fullest.size)}`,
            meta: percent(fullest),
          });

        if (firing.status === "fulfilled") {
          const others = fired.filter((a) => !OWN.has(a.labels.alertname));
          rows.push({
            title: "Alerts",
            subtitle: others.length ? [...new Set(others.map((a) => a.labels.alertname))].join(", ") : got(firing).via,
            meta: `${others.length} firing`,
            dot: others.length ? "bad" : "good",
            ...(others.length ? { tone: "bad" } : {}),
          });
        } else
          rows.push({ title: "Alerts", subtitle: firing.reason.message, meta: "unknown", dot: "warn", tone: "warn" });

        if (targets.status === "fulfilled") {
          const down = targets.value.filter((t) => t.value !== 1);
          rows.push({
            title: "Prometheus",
            subtitle: down.length
              ? `Down: ${[...new Set(down.map((t) => t.labels.job))].join(", ")}`
              : "All targets up",
            meta: `${targets.value.length - down.length} / ${targets.value.length}`,
            dot: down.length ? "bad" : "good",
            ...(down.length ? { tone: "bad" } : {}),
          });
        } else
          rows.push({
            title: "Prometheus",
            subtitle: targets.reason.message,
            meta: "unreachable",
            dot: "bad",
            tone: "bad",
          });

        if (jobs.status === "fulfilled" && jobs.value.length) {
          const now = Date.now();
          const age = (j) => (j.lastRun ? now - j.lastRun : Infinity);
          const oldest = [...jobs.value].sort((a, b) => age(b) - age(a))[0];
          const within = jobs.value.filter((j) => !j.failed && age(j) < ms(cfg.backupWarn)).length;
          const bad = jobs.value.filter((j) => j.failed);
          const tone = bad.length ? "bad" : within < jobs.value.length ? "warn" : undefined;
          rows.push({
            title: "Backups",
            subtitle: bad.length
              ? `Failed: ${bad.map((j) => j.name).join(", ")}`
              : `Oldest: ${oldest.name}, ${oldest.lastRun ? fmt.ago(oldest.lastRun) : "never"}`,
            meta: `${within} / ${jobs.value.length}`,
            dot: tone ?? "good",
            ...(tone ? { tone } : {}),
          });
        }

        if (units.status === "fulfilled") {
          const names = [...new Set(units.value.map((u) => u.labels.name))];
          rows.push({
            title: "Units",
            subtitle: names.length ? names.join(", ") : "None failed",
            meta: `${names.length} failed`,
            dot: names.length ? "bad" : "good",
            ...(names.length ? { tone: "bad" } : {}),
          });
        }
        return rows.sort((a, b) => (ORDER[a.tone] ?? 2) - (ORDER[b.tone] ?? 2));
      };

      // a storage card lists only what its entry names
      const storage = (pick) => ({
        title: "Storage",
        interval: 300_000,
        card: "list",
        async fetch() {
          const named = (re, list) =>
            re ? list().then((l) => l.filter((x) => new RegExp(`^(?:${re})$`).test(x.key))) : [];
          const [fills, firing] = await Promise.all([
            Promise.all([named(pick.mounts, disks), named(pick.spaces, spaces)]).then((f) => f.flat()),
            alerts().then(
              (a) => a.list,
              () => [],
            ),
          ]);
          // disks first, then spaces, each fullest first: a full disk and a full quota mean different things
          const items = fills
            .sort((a, b) => (a.kind === b.kind ? share(b) - share(a) : a.kind === "disk" ? -1 : 1))
            .map((f) => ({
              section: f.kind === "disk" ? "Disks" : "Spaces",
              title: cfg.names[f.key] ? f.name.replace(f.key, cfg.names[f.key]) : f.name,
              subtitle: `${fmt.bytes(f.used)} of ${fmt.bytes(f.size)}`,
              meta: percent(f),
              pct: Math.min(1, Math.max(0, share(f))),
              ...(full(f, firing) ? { dot: "bad", tone: "bad" } : {}),
            }));
          const bad = items.filter((i) => i.tone);
          return {
            type: "list",
            title: "Storage",
            icon: "disk",
            source,
            items,
            empty: "No disks or spaces reported",
            summary: items.length
              ? {
                  label: "Storage",
                  icon: "disk",
                  value: items[0].meta,
                  sub: items[0].title,
                  tone: bad.length ? "bad" : undefined,
                }
              : { label: "Storage", icon: "disk", value: "–" },
          };
        },
      });

      return {
        widgets: {
          status: {
            title: "Health",
            interval: 60_000,
            card: "list",
            async fetch() {
              const items = await rowsOf();
              const issues = items.filter((i) => i.tone);
              const word = `${issues.length} ${issues.length === 1 ? "issue" : "issues"}`;
              const tone = issues.length ? issues[0].tone : "good";
              return {
                type: "list",
                title: "Health",
                icon: "shield",
                href: cfg.href,
                source,
                items,
                ...(issues.length ? { note: word } : {}),
                summary: {
                  label: "Health",
                  icon: "shield",
                  value: issues.length ? word : "All good",
                  sub: issues[0]?.title,
                  tone,
                },
              };
            },
          },
          // a row per btrfs pool: its disks, name, profile, temperature and fill; a failing disk named
          drives: {
            title: "Drives",
            interval: 300_000,
            card: "list",
            async fetch() {
              const [devs, info, ratio, size, avail, smart, temp, status] = await Promise.all([
                query("node_btrfs_device_size_bytes"),
                query("node_btrfs_info"),
                query('node_btrfs_allocation_ratio{block_group_type="data"}'),
                query('node_filesystem_size_bytes{fstype="btrfs"}'),
                query('node_filesystem_avail_bytes{fstype="btrfs"}'),
                query("smartctl_device"),
                query('smartctl_device_temperature{temperature_type="current"}'),
                query("smartctl_device_smart_status"),
              ]);
              const many = manyHosts(devs);
              const on = (rows, host, device) =>
                rows.find((r) => r.labels.host === host && r.labels.device === device)?.value;
              // smartctl names the disk (sda, nvme0), btrfs the partition (sda1, nvme0n1p3)
              const diskOf = (host, part) =>
                smart
                  .filter((d) => d.labels.host === host && part.startsWith(d.labels.device))
                  .sort((a, b) => b.labels.device.length - a.labels.device.length)[0];
              const pools = new Map();
              for (const d of devs) {
                const key = `${d.labels.host}/${d.labels.uuid}`;
                if (!pools.has(key)) pools.set(key, { host: d.labels.host, uuid: d.labels.uuid, parts: [] });
                pools.get(key).parts.push(d.labels.device);
              }
              const items = [];
              let bad = 0;
              let count = 0;
              for (const pool of pools.values()) {
                const label = info.find((i) => i.labels.uuid === pool.uuid)?.labels.label || "system";
                const copies = ratio.find((r) => r.labels.uuid === pool.uuid)?.value ?? 1;
                const profile =
                  copies >= 2 ? (pool.parts.length > 1 ? "raid1" : "dup") : pool.parts.length > 1 ? "single" : "";
                const section = [label, profile, many ? pool.host : ""].filter(Boolean).join(" · ");
                const mounted = size.filter(
                  (f) => f.labels.host === pool.host && pool.parts.includes(f.labels.device.replace(/^\/dev\//, "")),
                );
                const members = pool.parts.sort().map((part) => {
                  const dev = diskOf(pool.host, part)?.labels.device;
                  return {
                    name: dev ?? part,
                    model: diskOf(pool.host, part)?.labels.model_name ?? part,
                    ok: dev ? on(status, pool.host, dev) === 1 : undefined,
                    c: dev ? on(temp, pool.host, dev) : undefined,
                  };
                });
                const failing = members.filter((m) => m.ok === false);
                bad += failing.length;
                count += members.length;
                // the same model once, with how many: 3× WDC WD80EFPX
                const models = [...new Set(members.map((m) => m.model))].map((model) => {
                  const n = members.filter((m) => m.model === model).length;
                  return n > 1 ? `${n}× ${model}` : model;
                });
                const temps = members.map((m) => m.c).filter((c) => c != null);
                const range = temps.length
                  ? Math.min(...temps) === Math.max(...temps)
                    ? `${temps[0]} °C`
                    : `${Math.min(...temps)}–${Math.max(...temps)} °C`
                  : "";
                const total = mounted[0]?.value;
                const free = mounted.length
                  ? avail.find((x) => x.labels.host === pool.host && x.labels.mountpoint === mounted[0].labels.mountpoint)
                      ?.value ?? 0
                  : undefined;
                const checked = members.some((m) => m.ok !== undefined);
                items.push({
                  // the disks, not a mountpoint: a pool holds any number of spaces
                  title: models.join(", "),
                  subtitle: [failing.length ? `${failing.map((m) => m.name).join(", ")} failing` : "", section, range]
                    .filter(Boolean)
                    .join(" · "),
                  ...(total
                    ? {
                        meta: `${fmt.bytes(total - free)} of ${fmt.bytes(total)}`,
                        pct: Math.min(1, Math.max(0, (total - free) / total)),
                      }
                    : {}),
                  ...(checked ? { dot: failing.length ? "bad" : "good" } : {}),
                  ...(failing.length ? { tone: "bad" } : {}),
                });
              }
              return {
                type: "list",
                title: "Drives",
                icon: "disk",
                source,
                items,
                empty: "No btrfs pools reported",
                summary: {
                  label: "Drives",
                  icon: "disk",
                  value: `${count} disks`,
                  sub: bad ? `${bad} failing` : "All healthy",
                  tone: bad ? "bad" : undefined,
                },
              };
            },
          },
          ...Object.fromEntries(Object.entries(cfg.storage).map(([name, pick]) => [`storage-${name}`, storage(pick)])),
        },
        async backups() {
          const now = Date.now();
          return (await backupJobs()).map((j) => ({
            name: j.name,
            source: j.unit,
            lastRun: j.lastRun,
            result: j.failed
              ? "failed"
              : j.lastRun
                ? now - j.lastRun >= ms(cfg.backupWarn)
                  ? "warning"
                  : "ok"
                : undefined,
          }));
        },
      };
    },
  });
