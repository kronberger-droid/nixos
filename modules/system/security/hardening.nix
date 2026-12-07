# Host-agnostic hardening: sshd policy, fail2ban, kernel sysctls, auditd and
# the sudo defaults. No firewall policy in here, since that is where hosts
# legitimately differ (workstations open SSH on tailscale0 only, the
# homeserver serves the LAN). Workstations get this through security.nix;
# the homeserver, which does not import common.nix, imports it directly.
# Before this split the homeserver carried a hand-copied version of every
# block below, without the mkDefaults, and had already drifted.
{
  pkgs,
  lib,
  username,
  ...
}: {
  services = {
    # Fail2ban for SSH protection, through nixpkgs' own `sshd` jail: it
    # follows openssh.ports, reads the journal, and takes maxretry/bantime
    # from here. mkDefault so security.nix can turn it off on the
    # workstations, where SSH is only reachable over tailscale0.
    fail2ban = {
      enable = lib.mkDefault true;
      maxretry = 3;
      bantime = "1h";
      bantime-increment = {
        enable = true;
        maxtime = "168h"; # 1 week
        factor = "4";
      };
    };

    openssh = {
      enable = true;
      # Never open port 22 everywhere from here. Each host decides where SSH
      # is reachable: security.nix puts it on tailscale0, the homeserver
      # lists it for the LAN explicitly.
      openFirewall = false;
      settings = {
        PasswordAuthentication = false;
        PermitRootLogin = "no";

        KbdInteractiveAuthentication = false;
        PubkeyAuthentication = true;
        X11Forwarding = false;

        # Connection limits
        MaxAuthTries = 3;
        MaxSessions = 10;
        MaxStartups = "10:30:60";

        # Timeout settings
        ClientAliveInterval = 300;
        ClientAliveCountMax = 2;
        LoginGraceTime = 30;

        # List option, so a host with extra accounts (homeserver: nix-remote,
        # wiesinger) appends to this rather than replacing it.
        AllowUsers = [username];

        # Algorithm allowlists. These have to live in `settings`, not
        # extraConfig: nixpkgs writes its own KexAlgorithms/Ciphers/Macs
        # lines into sshd_config before extraConfig, and sshd takes the
        # first occurrence of a keyword, so the extraConfig copies these
        # replace were never in effect. Through `settings` they replace
        # nixpkgs' defaults instead of trailing them.
        KexAlgorithms = [
          "mlkem768x25519-sha256"
          "sntrup761x25519-sha512"
          "curve25519-sha256"
          "curve25519-sha256@libssh.org"
          "diffie-hellman-group16-sha512"
          "diffie-hellman-group18-sha512"
        ];
        Ciphers = [
          "chacha20-poly1305@openssh.com"
          "aes256-gcm@openssh.com"
          "aes128-gcm@openssh.com"
          "aes256-ctr"
          "aes192-ctr"
          "aes128-ctr"
        ];
        Macs = [
          "hmac-sha2-256-etm@openssh.com"
          "hmac-sha2-512-etm@openssh.com"
          "umac-128-etm@openssh.com"
        ];
        HostKeyAlgorithms = "ssh-ed25519,ssh-ed25519-cert-v01@openssh.com,sk-ssh-ed25519@openssh.com,rsa-sha2-256,rsa-sha2-512";
        PubkeyAcceptedAlgorithms = "ssh-ed25519,ssh-ed25519-cert-v01@openssh.com,sk-ssh-ed25519@openssh.com,rsa-sha2-256,rsa-sha2-512";
      };
    };
  };

  # Kernel security hardening (mkDefault so host-specific configs can override)
  boot.kernel.sysctl = {
    # Network security
    "net.ipv4.conf.all.send_redirects" = lib.mkDefault 0;
    "net.ipv4.conf.default.send_redirects" = lib.mkDefault 0;
    "net.ipv4.conf.all.accept_redirects" = lib.mkDefault 0;
    "net.ipv4.conf.default.accept_redirects" = lib.mkDefault 0;
    "net.ipv4.conf.all.secure_redirects" = lib.mkDefault 0;
    "net.ipv4.conf.default.secure_redirects" = lib.mkDefault 0;
    "net.ipv6.conf.all.accept_redirects" = lib.mkDefault 0;
    "net.ipv6.conf.default.accept_redirects" = lib.mkDefault 0;
    "net.ipv4.conf.all.accept_source_route" = lib.mkDefault 0;
    "net.ipv4.conf.default.accept_source_route" = lib.mkDefault 0;
    "net.ipv6.conf.all.accept_source_route" = lib.mkDefault 0;
    "net.ipv6.conf.default.accept_source_route" = lib.mkDefault 0;

    # IP spoofing protection
    "net.ipv4.conf.all.rp_filter" = lib.mkDefault 1;
    "net.ipv4.conf.default.rp_filter" = lib.mkDefault 1;

    # Ignore broadcast ping requests (keep unicast ICMP for path MTU discovery)
    "net.ipv4.icmp_echo_ignore_broadcasts" = lib.mkDefault 1;

    # Log Martians
    "net.ipv4.conf.all.log_martians" = lib.mkDefault 1;
    "net.ipv4.conf.default.log_martians" = lib.mkDefault 1;

    # TCP SYN flood protection
    "net.ipv4.tcp_syncookies" = lib.mkDefault 1;
    "net.ipv4.tcp_max_syn_backlog" = lib.mkDefault 2048;
    "net.ipv4.tcp_synack_retries" = lib.mkDefault 2;
    "net.ipv4.tcp_syn_retries" = lib.mkDefault 5;

    # Kernel security
    "kernel.dmesg_restrict" = lib.mkDefault 1;
    "kernel.kptr_restrict" = lib.mkForce 2; # nixpkgs defaults to 1, we want stricter
    "kernel.yama.ptrace_scope" = lib.mkDefault 1;
    "kernel.kexec_load_disabled" = lib.mkDefault 1;

    # No core dumps of setuid programs (the kernel default, pinned). Other
    # processes still dump through systemd-coredump, which `coredumpctl`
    # relies on.
    "fs.suid_dumpable" = lib.mkDefault 0;

    # Virtual memory security. `vm.mmap_rnd_bits` (32) and
    # `vm.mmap_rnd_compat_bits` (16) are now set by nixpkgs in
    # `nixos/modules/config/sysctl.nix` with a unique-valued option type,
    # which rejects same-priority duplicates. Leave them to nixpkgs.
    "vm.mmap_min_addr" = lib.mkDefault 65536;

    # Reboot on kernel oops/panic to avoid unstable state
    "kernel.panic_on_oops" = lib.mkDefault 1;
    "kernel.panic" = lib.mkDefault 10;
  };

  security = {
    # Audit system
    # auditd rotates its own log, by size: five 8 MiB files, oldest dropped.
    # Not logrotate: auditd takes its USR1 as "rotate now" and skips that
    # with the default num_logs < 2, so it kept writing to the renamed file.
    auditd = {
      enable = true;
      settings = {
        max_log_file = 8;
        max_log_file_action = "rotate";
        num_logs = 5;
      };
    };
    audit = {
      enable = true;
      # systemd loads enough BPF programs before auditd attaches to overflow
      # the default 1024 hold queue, dropping early boot records.
      backlogLimit = 8192;
      rules = [
        # Log all administrative actions
        "-w /etc/passwd -p wa -k identity"
        "-w /etc/group -p wa -k identity"
        "-w /etc/shadow -p wa -k identity"
        "-w /etc/sudoers -p wa -k identity"
        # No faillog/lastlog/tallylog watches: nothing writes those files.
        # The PAM stacks load pam_faillock (tallies in /run/faillock) and
        # util-linux's pam_lastlog2 (/var/lib/lastlog/lastlog2.db). P14E
        # has no faillog or tallylog at all and an empty lastlog untouched
        # since install.
        # utmp/wtmp/btmp watches removed: those files are touched on every
        # login, logout, and `who`, generating constant audit records that
        # duplicate systemd-logind's own session journal.
      ];
    };

    # sudo-rs defaults (sudo-rs itself is enabled in core/users.nix on
    # workstations and directly in the homeserver's config)
    sudo-rs.extraConfig = ''
      Defaults timestamp_timeout=5
      Defaults passwd_timeout=1
      Defaults use_pty
      # env_reset drops EDITOR, so `sudo agenix -e` had no editor to open.
      # Root runs whatever these name, which only someone holding my sudo
      # password can set for it.
      Defaults env_keep += "EDITOR VISUAL"
    '';
  };

  # System monitoring and intrusion detection
  environment.systemPackages = with pkgs; [
    lynis
  ];
}
