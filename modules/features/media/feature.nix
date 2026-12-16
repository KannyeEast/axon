{
  axon.features.media = {
    description = "Movies and shows: Jellyfin on servers, with Seerr for requests while the cluster runs the *arr stack; the Jellyfin player on desktops";
    classes = [
      "desktop"
      "server"
    ];
    # only its server side keeps data
    spaces.server = [ "media" ];
  };
}
