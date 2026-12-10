# The homeserver's addresses, for everything that dials it or must not. A
# plain attrset like host-keys.nix, so agenix-free and nixpkgs-free callers
# (syncthing-devices.nix, droid) can import it too. The tailnet ones are
# Tailscale's assignment and only change if the node is re-registered.
#
# Dial the tailnet6 address. The phone's carrier hands out CGNAT addresses
# inside Tailscale's 100.64.0.0/10, and Android then routes 100.x out over
# mobile data. fd7a:: cannot clash. This node keeps its tailnet IPv4 too, for
# wiesinger's containers, so the MagicDNS name answers with both and a client
# prefers the IPv4 one: a literal, not the name. Brackets inside a URL.
{
  tailnet4 = "100.92.46.97";
  tailnet6 = "fd7a:115c:a1e0::35:2e61";
  lan4 = "192.168.2.54";
  lanSubnet = "192.168.2.0/24";

  # Matrix (services/matrix.nix). The server name is permanent: it is in
  # every user and room ID. The URL is `tailscale serve` on the homeserver,
  # HTTPS with a tailnet certificate, reachable from the tailnet only.
  matrixServerName = "kron-berger.com";
  matrixUrl = "https://homeserver.tailc7340c.ts.net";
}
