{
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

  outputs =
    { nixpkgs, ... }:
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
        in
        {
          default = pkgs.mkShell {
            packages = with pkgs; [
              nodejs_26
              pnpm
              rustc
              # Cargo 1.99 は registry.global-min-publish-age を無視する。
              rustPackages_1_100.cargo
              rustfmt
              clippy
              etcd_3_6
              protobuf
              openssl
              moon
              lean4
              unzip
              git
              curl
            ];
          };
        }
      );
    };
}
