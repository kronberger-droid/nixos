#!@nu@/bin/nu --no-std-lib

# enroll-tpm: bind the LUKS root to the TPM, the last step of an install.
# The policy is PCR 7 (the Secure Boot state) plus PCR 15 at all zeros, and
# modules/system/boot/secureboot-tpm.nix has the reasoning. This exists so
# that the two ways of getting it wrong are refused instead of enrolled:
#
#   - PCR 15 reads zero on the running system. Then nothing measures the
#     unlock, "PCR 15 is zero" holds forever, and the policy protects
#     nothing.
#   - The value in the policy is the one just read. The key is released
#     before the unlock, when PCR 15 is still zero, so that slot never
#     opens the disk. The zeros below are the value.

const ZERO = "0000000000000000000000000000000000000000000000000000000000000000"
const PCR15 = "/sys/class/tpm/tpm0/pcr-sha256/15"

def fail [msg: string] {
  error make --unspanned {msg: $msg}
}

# Seal the LUKS root against PCR 7 and an untouched PCR 15.
def main [
  --device: string = "@device@" # the LUKS partition
  --allow-no-secure-boot # enroll with Secure Boot off: for the VM test only
] {
  if (^id -u | str trim) != "0" {
    fail "run as root: sudo enroll-tpm"
  }
  if not ($PCR15 | path exists) {
    fail $"no ($PCR15): this machine has no TPM 2.0, or its sha256 bank is off"
  }
  let now = (open --raw $PCR15 | str trim | str downcase)
  if $now == $ZERO {
    fail "PCR 15 is all zeros: unlocking the root was not measured, so a policy on it would always hold. Enroll nothing; a TPM PIN is the alternative."
  }

  let sb = (^sbctl status --json | from json | get secure_boot)
  if not $sb {
    if $allow_no_secure_boot {
      print "   ! Secure Boot is off: PCR 7 means little here. Fine for the test."
    } else {
      fail "Secure Boot is off. Enrolling now seals against the wrong PCR 7, and with it off anything booted from a stick is handed the key. Turn it on first."
    }
  }

  print $"==> PCR 15 is ($now | str substring 0..<16)..., so the unlock is measured"
  print $"==> enrolling ($device) against PCR 7 and PCR 15 = 0"
  ^systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto $"--tpm2-pcrs=7+15:sha256=($ZERO)" $device
  print "    Reboot: no passphrase prompt. Keep the passphrase, it is the fallback"
  print "    after a firmware update changes PCR 7."
}
