# Each secret goes to the hosts that read it, plus `editor`, so it can
# still be edited and re-keyed from one place. Every recipient can read its
# secrets for as long as the ciphertext exists, and git keeps it forever, so
# a host that does not use a secret should not be able to open it.
let
  inherit (import ./pq-recipients.nix) intelNuc homeserver P14E;
  # spectre is off the list: seldom booted, it would be the weakest holder
  # of every workstation secret. It is to get kronberger-password.age and
  # nothing else, once its recipient exists (docs/workflow.md, Giving a host
  # its key). Until then it boots without a login password.
  workstations = [intelNuc P14E];
  # The identity that edits and re-keys: intelNuc's PQ key, root only and in
  # a desktop that does not leave the house, unlike the laptops. Edit with
  #
  #   sudo agenix -e <name>.age -i /var/lib/agenix/identity.txt
  #
  # The hardware key once meant for this (age-plugin-yubikey) is out until
  # PIV can do ML-KEM: a classic recipient on a file blocks the PQ ones.
  editor = intelNuc;
  # agenix evaluates this file on its own, without nixpkgs, hence no lib.
  for = hosts:
    hosts
    ++ (
      if builtins.elem editor hosts
      then []
      else [editor]
    );
in {
  "kronberger-password.age".publicKeys = for workstations;
  "pia-credentials.age".publicKeys = for workstations;
  "tuwien-vpn-password.age".publicKeys = for workstations;
  "github-token.age".publicKeys = for workstations;
  "nix-github-token.age".publicKeys = for workstations;
  # Classic PAT (repo + read:org) for the `gh` CLI, and thus gh-dash. Kept apart
  # from github-token so the Claude Code GitHub plugin and gh don't have to
  # share a scope set. Classic rather than fine-grained since gh-dash queries
  # `repository.branchProtectionRules`, which fine-grained PATs can't reach on
  # repos you don't administer (dlvhdr/gh-dash#562).
  "gh-dash-token.age".publicKeys = for workstations;
  # HackMD API token (hackmd.io > Settings > API). Contents: the bare token,
  # one line. Read from the file on demand, not exported into the environment.
  "hackmd-token.age".publicKeys = for workstations;
  # Tailscale API access token (admin console > Settings > Keys), for
  # changing tailnet settings from the shell. Contents: the bare token
  # (tskey-api-...), one line. Read on demand, not exported. Expires after
  # at most 90 days, so expect to re-mint it.
  "tailscale-api-token.age".publicKeys = for workstations;
  # TU coLAB (Confluence Data Center) personal access token, from colab's
  # profile > Settings > Personal Access Tokens. Contents: the bare token,
  # one line. Read by the colab MCP server at its start (users/kronberger.nix).
  "colab-token.age".publicKeys = for workstations;
  # Anthropic API key for Pi, from the console org that gets the monthly API
  # credit. Contents: the bare key, one line. Pi reads it through a `!cat`
  # entry in ~/.pi/agent/auth.json; never exported, or Claude Code would bill
  # the API instead of the subscription.
  "anthropic-api-key.age".publicKeys = for workstations;
  # GMX mailbox login for IMAP (Claude drafts into the Drafts folder). Contents,
  # two lines: the address, then the password (an app password if 2FA is on).
  "gmx-mail-credentials.age".publicKeys = for workstations;
  # TU Wien mailbox password for IMAP/SMTP as mkronber@intern.tuwien.ac.at.
  # Contents: the bare password, one line.
  "tuwien-mail-password.age".publicKeys = for workstations;
  # Fine-grained PAT for the Claude Code sandbox account
  # (modules/system/security/agent-sandbox.nix), GH_TOKEN for `gh`, git and
  # the github plugin. Resource owner my account, all of my repositories;
  # contents and pull requests read/write, actions and commit statuses read,
  # nothing else. A ruleset requiring a PR on main is what keeps it to
  # branches. Contents: the bare token, one line.
  "claude-github-token.age".publicKeys = for workstations;
  # The workstation sandbox's PAT on the nushell org: nushell/nushell,
  # nushell/reedline and nushell/nu_scripts; pull requests and issues
  # read/write, no contents, short expiry. Only the `github-nushell` MCP
  # server reads it (users/claude.nix), through a headers helper, so it is
  # never in the environment. The homeserver keeps its own narrower one
  # below. Contents: the bare token, one line.
  "claude-nushell-token.age".publicKeys = for workstations;
  # The homeserver sandbox's own fine-grained PAT, apart from the one above
  # so the always-on, remotely reachable sandbox can be revoked alone. All
  # of my repositories; contents, pull requests and issues read/write; no
  # workflows, no administration. A ruleset requiring a PR on main is what
  # keeps it to branches. Contents: the bare token, one line.
  "claude-github-token-homeserver.age".publicKeys = for [homeserver];
  # A second fine-grained PAT for the homeserver sandbox, with resource owner
  # the nushell org: nushell/nushell and nushell/reedline, Issues read/write,
  # nothing else, short expiry. Only the issue sweep's posting scripts read
  # it (from /run/claude-sandbox/nushell-token); it is never GH_TOKEN, so
  # everything else in the sandbox keeps only the token above. Contents: the
  # bare token, one line.
  "claude-nushell-token-homeserver.age".publicKeys = for [homeserver];
  "tunet-credentials.age".publicKeys = for workstations;
  "tuwien-vpn-totp.age".publicKeys = for workstations;
  "spotify-password.age".publicKeys = for workstations;
  "sftp-password.age".publicKeys = for workstations;
  # rbw's device_id, one per host: the UUID Bitwarden knows the device by.
  # Not a password, but with it and the master password the new-device
  # email check is skipped, thus not in plaintext. Only the named host
  # installs its file (security/agenix.nix); it and `editor` can re-key.
  "rbw-device-id-intelNuc.age".publicKeys = for [intelNuc];
  "rbw-device-id-P14E.age".publicKeys = for [P14E];
  # Mullvad WireGuard private key, one per host: each is a device on the
  # account with its own tunnel addresses (system/networking/mullvad.nix).
  # Contents: the base64 key, one line.
  "mullvad-wg-key-intelNuc.age".publicKeys = for [intelNuc];
  "mullvad-wg-key-P14E.age".publicKeys = for [P14E];
  # The homeserver's, for its Tailscale exit node (mullvad-exit.nix).
  "mullvad-wg-key-homeserver.age".publicKeys = for [homeserver];
  # Server-only. The escrow is `editor` alone: a dead homeserver disk does
  # not take the cache signing key or the tunnel credentials with it as long
  # as intelNuc's agenix identity survives (4811a66 escrowed these to all three
  # workstations; 17d1aec narrowed them to the readers plus editor). After
  # editing this list the .age files must be re-encrypted (`agenix -r`)
  # where a current recipient's private key lives.
  "cache-private-key.age".publicKeys = for [homeserver];
  # bcrypt htpasswd line — only the server needs it.
  "radicale-htpasswd.age".publicKeys = for [homeserver];
  # plaintext CardDAV password: the user machines (pimsync) need it, and so
  # does the homeserver's TISS calendar mirror, which writes into Radicale.
  "radicale-password.age".publicKeys = for (workstations ++ [homeserver]);
  # TISS calendar feed URL with its token (Terminkalender > iCal export).
  # Contents: the bare URL, one line. Anyone holding it can read the schedule.
  "tiss-calendar-url.age".publicKeys = for [homeserver];
  # Cloudflare Tunnel credentials JSON, written by `cloudflared tunnel create`.
  # Contains the tunnel secret — anyone holding it can serve traffic on the
  # tunnel's hostnames. Only the server runs cloudflared.
  "cloudflared-website.age".publicKeys = for [homeserver];
  # ZOTERO_DAV_USER / ZOTERO_DAV_PASSWORD for the WebDAV server backing Zotero
  # file sync. Only the server reads it. The password is stored as
  # `{bcrypt}<hash>`, which webdav 6 requires; the Zotero clients hold the
  # plain password in their own settings store, not from here.
  "webdav-zotero.age".publicKeys = for [homeserver];
  # MAUTRIX_WHATSAPP_BRIDGE_LOGIN_SHARED_SECRET=as_token:<token>, the
  # double-puppet appservice token (services/matrix.nix). Anyone holding it
  # can act as any user on the Matrix server. Only the server reads it.
  "mautrix-whatsapp-env.age".publicKeys = for [homeserver];
  # The two appservice registrations tuwunel loads at startup, tokens and
  # all: the bridge's own (from `mautrix-whatsapp -g`) and the double-puppet
  # one, whose as_token is the one in mautrix-whatsapp-env.
  "mautrix-whatsapp-registration.age".publicKeys = for [homeserver];
  "matrix-doublepuppet-registration.age".publicKeys = for [homeserver];
  # For the nightly flake-autoupdate job (services/flake-autoupdate.nix),
  # which pushes update branches and opens PRs on its own. Both are the bare
  # token, one line. github: a fine-grained PAT on nixos, lab-servers and
  # oo7-nixos with Contents and Pull requests read/write, nothing else.
  # claude: the output of `claude setup-token`, a subscription OAuth token.
  "flake-update-github-token.age".publicKeys = for [homeserver];
  "flake-update-claude-token.age".publicKeys = for [homeserver];
  # The homeserver backup (services/backup.nix, which says what goes in
  # each). restic runs once all three exist.
  "restic-repository.age".publicKeys = for [homeserver];
  "restic-password.age".publicKeys = for [homeserver];
  "restic-env.age".publicKeys = for [homeserver];
}
