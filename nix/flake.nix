{
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
  inputs.rust-overlay = {
    url = "github:oxalica/rust-overlay";
    inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs =
    { nixpkgs, rust-overlay, ... }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-darwin"
      ];
    in
    {
      devShells = nixpkgs.lib.genAttrs systems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          rust = rust-overlay.lib.mkRustBin { } pkgs;
        in
        {
          fuzz = pkgs.mkShell {
            packages = [ pkgs.cargo-fuzz rust.nightly.latest.minimal ];
          };
          default = pkgs.mkShell {
            packages = with pkgs; [
              nodejs_26
              pnpm
              rustc
              cargo
              rustfmt
              clippy
              cargo-nextest
              cargo-mutants
              moon
            ];
          };
        }
      );
    };
}
