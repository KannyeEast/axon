# Rootless Docker on desktops: DOCKER_HOST for shells, and a prune on nh's schedule.
{ lib, ... }:
{
  flake.modules.nixos.dev =
    { config, ... }:
    lib.mkIf (config.axon.host.class == "desktop") {
      # ── service ────────
      virtualisation.docker.rootless = {
        setSocketVariable = true;
        # docker system prune: stopped containers, unused networks, dangling images and build cache
        autoPrune = {
          enable = true;
          dates = config.programs.nh.clean.dates;
        };
      };
    };
}
