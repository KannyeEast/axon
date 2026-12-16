# One person per host. Who may log in comes from cluster.toml [ssh], declared once,
# on the side that holds the key.
{ lib, ... }:
{
  flake.modules.nixos.core =
    { config, ... }:
    let
      inherit (config.axon) cluster host user;

      inbound = lib.attrNames (lib.filterAttrs (_: targets: lib.elem host.name targets) cluster.ssh);

      keyOf =
        member:
        if cluster.hosts ? ${member} then
          cluster.hosts.${member}.user.key
        else if (cluster.external.${member}.key or null) != null then
          cluster.external.${member}.key
        else
          throw "cluster.toml: ${member} logs in via [ssh] but has no key; give [external.${member}] a key";

      keys = map keyOf inbound;
    in
    {
      # ── settings ────────
      users.mutableUsers = false;
      users.users.${user.name} = {
        isNormalUser = true;
        uid = 1000; # fixed, so an existing /home keeps its owner across reinstalls
        extraGroups = [
          "wheel"
          "networkmanager"
        ];
        hashedPasswordFile = config.sops.secrets."user/password".path;
        openssh.authorizedKeys.keys = keys;
      };

      users.users.root.openssh.authorizedKeys.keys = keys;
      security.sudo.extraConfig = "Defaults lecture=never";

      # ── secrets ────────
      sops.secrets."user/password".neededForUsers = true;

      # ── contracts ────────
      axon.secretKinds."user/password".kind = "password";
    };
}
