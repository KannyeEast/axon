// Read by modules/features/gateway/overview.nix: Valet's `cluster-links`, the cluster's links to outside pages, one list by group.
import { readFileSync } from "node:fs";

export default ({ z, defineIntegration }) =>
  defineIntegration({
    type: "cluster-links",
    name: "Cluster links",
    config: z
      .object({ file: z.string().describe("The JSON of axon.clusterLinks: name to { url, group }.") })
      .strict(),
    create(cfg) {
      const links = JSON.parse(readFileSync(cfg.file, "utf8"));
      const items = Object.entries(links)
        .sort(([a, x], [b, y]) => x.group.localeCompare(y.group) || a.localeCompare(b))
        .map(([name, l]) => ({
          id: `${l.group}/${name}`,
          section: l.group,
          title: name,
          meta: new URL(l.url).hostname,
          href: l.url,
        }));
      return {
        widgets: {
          all: {
            title: "Links",
            interval: 3_600_000,
            card: "list",
            async fetch() {
              return { type: "list", title: "Links", icon: "bookmark", items, empty: "No links" };
            },
          },
        },
      };
    },
  });
