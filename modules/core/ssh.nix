# SSH: the server, with its host key in /persist, and the host keys this machine trusts.
{ lib, ... }:
let
  # forges are trusted from the first boot, so a fresh install can clone over ssh
  forges = {
    "github.com" = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";
    "codeberg.org" = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIVIC02vnjFyL+I4RHfvIGNtOgJMe769VTF1VR4EB3ZB";
    "gitlab.com" = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAfuCHKVTjquxvt6CM6tdG4SLp1Btn/nOeHHE5UOzRdf";
  };
in
{
  flake.modules.nixos.core =
    { config, ... }:
    let
      inherit (config.axon) cluster overlay;
    in
    {
      # ── settings ────────
      services.openssh = {
        enable = true;
        # deliberate: a lost key must not lock you out of a machine you can't walk to
        settings.PasswordAuthentication = true;
        # the host key is the machine's identity: it decrypts secrets.json, so it lives in /persist
        hostKeys = [
          {
            path = "/persist/etc/ssh/ssh_host_ed25519_key";
            type = "ed25519";
          }
        ];
        # on a host in the overlay only there, so no other network (a café's Wi-Fi) sees a login
        openFirewall = overlay.network == null;
      };
      programs.ssh.knownHosts =
        lib.mapAttrs (_: publicKey: { inherit publicKey; }) forges
        // lib.mapAttrs (_: data: { publicKey = data.host.key; }) cluster.hosts;

      # ── contracts ────────
      axon.overlay.tcpPorts = config.services.openssh.ports;

      # ── registration ────────
      axon.services.ssh = {
        units = [ "sshd" ];
        backup.paths = [ "/persist/etc/ssh" ];
      };
    };
}
