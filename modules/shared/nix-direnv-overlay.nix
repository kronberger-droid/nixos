# nix-direnv 3.2.0 watches the cached profile's `.rc` file and also touches it
# on every cached load, so two shells in one project make each other reload at
# every prompt (nix-direnv #786, #810). This is the upstream fix, #790, which
# drops the touch. Drop the file once nixpkgs has a release newer than 3.2.0;
# the patch fails to apply then, so it cannot linger unnoticed.
#
# The touch kept `nh clean` off dev shells in use. Pass it `--keep-one` instead.
final: prev: {
  # resholve wraps the package proper as its `src`, so the patch goes there; on
  # the outer derivation it would come after `direnvrc` is already rewritten.
  nix-direnv = prev.nix-direnv.overrideAttrs (old: {
    src = old.src.overrideAttrs (inner: {
      patches =
        (inner.patches or [])
        ++ [
          (final.fetchpatch {
            name = "dont-refresh-gcroots.patch";
            url = "https://github.com/nix-community/nix-direnv/commit/94e4fe0c96eb995cc29725e09cd7168b8e7fe886.patch";
            hash = "sha256-nhIKPK3Mw6y3Ef5c0M51Pm1IAyeWPm1qeA++UXUfbY4=";
          })
        ];
    });
  });
}
