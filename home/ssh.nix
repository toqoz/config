{ ... }:
{
  home.file.".ssh/config".text = ''
    TCPKeepAlive yes
    ServerAliveInterval 60
    ServerAliveCountMax 5

    Include ~/.config/nix-contexts/ssh/config

    Host *
      # OpenSSH 10.3 ignores deprecated aliases like "lowdelay throughput".
      IPQoS af21 cs1
  '';
}
