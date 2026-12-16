{
  axon.features.gateway = {
    description = "Front door for the cluster: HTTPS, single sign-on, DNS filtering, the public tunnel and the start page";
    classes = [ "server" ];
    metrics.caddy.port = 9180;
  };
}
