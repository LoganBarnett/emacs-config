# The ultimate editor.
# NixOS / nix-darwin module.  The Emacs derivation itself lives in
# emacs-package.nix so it can also be built directly via `nix build .#default`.
{ lib, pkgs, emacs-flake-inputs, ... }: {
  environment.systemPackages = [
    # For ob-dsq support.
    pkgs.dsq
    (pkgs.callPackage ./emacs-package.nix {
      inherit emacs-flake-inputs;
    })
  ] ++ [(
    if pkgs.stdenv.hostPlatform.isDarwin
    then pkgs.pinentry_mac
    else pkgs.pinentry
  )];
}
