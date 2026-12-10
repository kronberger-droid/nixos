# Post-quantum age recipients (age1pq1...), one per host, the public halves
# of the identities security/agenix-identity.nix makes on each host's first
# boot of that module. Read one off its host with
#
#   sudo rage-keygen -y /var/lib/agenix/identity.txt            # intelNuc, spectre
#   sudo rage-keygen -y /persist/var/lib/agenix/identity.txt    # P14E, homeserver
#
# and paste it in place of the null. Nothing reads this file yet: re-keying
# means secrets.nix importing it instead of modules/shared/host-keys.nix,
# and every host listed on a secret needs its recipient first, since age
# will not encrypt one file to PQ and classic recipients together. A null
# left in there fails `agenix -r` rather than encrypting to fewer hosts.
#
# A reinstall that makes a new identity means updating it here and
# re-keying, like a new host key does for host-keys.nix today.
{
  intelNuc = null;
  spectre = null;
  homeserver = null;
  P14E = null;
}
