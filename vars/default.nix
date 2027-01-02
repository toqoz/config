# Values that more than one module or host definition needs to agree on. Keep
# this file small: an option default belongs in the module that owns the option.
rec {
  hosts = {
    remilis = "remilis";
    forge01 = "forge01";
    builder01 = "builder01";
    harbor01 = "harbor01";
    ras01 = "ras01";
  };

  objectStorage = {
    s3Port = 7070;
    iamPort = 7071;
    hosts = [ "remilis" "forge01" "ras01" "grokbot" "muse" ];
  };

  otelLgtm = {
    host = hosts.harbor01;
    grafanaPort = 3370;
    otlpGrpcPort = 43170;
    otlpHttpPort = 43180;
    prometheusPort = 9090;
    quotaApiPort = 3371;
  };
}
