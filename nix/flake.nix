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
              cargo
              rustfmt
              clippy
              cargo-nextest
              cargo-fuzz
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
