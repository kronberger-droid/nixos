{
  config,
  pkgs,
  ...
}: let
  configFile = "${config.xdg.configHome}/himalaya/config.toml";

  # The GMX address is not in the repo either: it is line 1 of the same
  # secret, and himalaya has no command form for a username. So `himalaya`
  # is a wrapper that writes the three keys needing it to a private overlay
  # in the runtime dir (tmpfs, 0700) and hands both files to the real one;
  # himalaya merges a `:`-separated HIMALAYA_CONFIG, later on top. A
  # HIMALAYA_CONFIG already set wins. First in the join, so its bin/himalaya
  # shadows the real one, whose man pages and completions stay.
  wrapper = pkgs.writeShellScriptBin "himalaya" ''
    set -eu
    dir="''${XDG_RUNTIME_DIR:?}/himalaya"
    mkdir -p -m 700 "$dir"
    addr=$(sed -n 1p /run/secrets/gmx-mail-credentials)
    tmp=$(mktemp "$dir/gmx.XXXXXX")
    printf '[accounts.gmx]\nemail = "%s"\nimap.sasl.plain.username = "%s"\nsmtp.sasl.plain.username = "%s"\n' \
      "$addr" "$addr" "$addr" > "$tmp"
    mv -f "$tmp" "$dir/gmx.toml"
    export HIMALAYA_CONFIG="''${HIMALAYA_CONFIG:-${configFile}:$dir/gmx.toml}"
    exec ${pkgs.himalaya}/bin/himalaya "$@"
  '';
in {
  # himalaya 2.x, with a hand-written config. home-manager's programs.himalaya
  # module still renders the 1.x schema, which 2.x rejects.
  #
  # The password is never in this file or in the store: each account runs a
  # command that prints it from the agenix secret (security/agenix.nix, two
  # lines: address, then password). That also keeps it out of Claude's context,
  # since reading mail only needs `himalaya envelope list` and friends. Debug
  # and trace output echo the auth exchange, so claude.nix denies those flags.
  home.packages = [
    (pkgs.symlinkJoin {
      name = "himalaya-${pkgs.himalaya.version}";
      paths = [wrapper pkgs.himalaya];
    })
  ];

  # Not valid on its own: the gmx account's address and logins come from
  # the overlay above.
  xdg.configFile."himalaya/config.toml".text = ''
    [accounts.gmx]
    default = true
    display-name = "Martin Kronberger"

    mailbox.alias.inbox = "INBOX"
    mailbox.alias.sent = "Gesendet"
    mailbox.alias.drafts = "Entwürfe"
    mailbox.alias.trash = "Gelöscht"

    imap.server = "imap.gmx.net"
    imap.tls.provider = "rustls"
    imap.sasl.plain.password.command = "sed -n 2p /run/secrets/gmx-mail-credentials"

    smtp.server = "mail.gmx.net"
    smtp.tls.provider = "rustls"
    smtp.sasl.plain.password.command = "sed -n 2p /run/secrets/gmx-mail-credentials"

    # TU Wien. Mail goes out and comes in as the institute alias, but the
    # login is the central account on the intern domain. IMAP is implicit TLS
    # on 993; SMTP has nothing on 465, so it is STARTTLS on 587. The server
    # advertises GSSAPI, NTLM and LOGIN only and rejects PLAIN, hence
    # sasl.login for SMTP.
    [accounts.tuwien]
    email = "kronberger@iap.tuwien.ac.at"
    display-name = "Martin Kronberger"

    mailbox.alias.inbox = "Inbox"
    mailbox.alias.sent = "Sent Items"
    mailbox.alias.drafts = "Drafts"
    mailbox.alias.trash = "Deleted Items"

    imap.server = "mail.tuwien.ac.at"
    imap.tls.provider = "rustls"
    imap.sasl.plain.username = "mkronber@intern.tuwien.ac.at"
    imap.sasl.plain.password.command = "cat /run/secrets/tuwien-mail-password"

    smtp.server = "smtp://mail.tuwien.ac.at:587"
    smtp.starttls = true
    smtp.tls.provider = "rustls"
    smtp.sasl.login.username = "mkronber@intern.tuwien.ac.at"
    smtp.sasl.login.password.command = "cat /run/secrets/tuwien-mail-password"
  '';
}
