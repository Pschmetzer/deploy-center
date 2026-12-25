# The `deploys` CLI as a Nix package: `nix run github:Pschmetzer/deploy-center -- --version`, or
# `nix profile install github:Pschmetzer/deploy-center`. The same files as the release tarball (scripts/package-cli.sh).
# jq, curl, perl and git are put at the end of PATH, so your own come first; vercel, gh and the other host CLIs are yours.
{
  description = "deploys, the Deploy Center CLI: what is not live yet, and deploy it when you say so";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs = { self, nixpkgs }:
    let
      lib = nixpkgs.lib;
      forAll = f: lib.genAttrs [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ]
        (system: f nixpkgs.legacyPackages.${system});
    in
    {
      packages = forAll (pkgs: rec {
        deploys = pkgs.stdenvNoCC.mkDerivation {
          pname = "deploys";
          version = lib.fileContents ./VERSION;
          src = self;
          nativeBuildInputs = [ pkgs.makeWrapper ];
          buildInputs = [ pkgs.bash ];
          dontBuild = true;
          installPhase = ''
            runHook preInstall
            to=$out/lib/deploys
            mkdir -p $to/app $to/docs $to/man $to/integrations/hooks $to/integrations/lib
            cp -r deploys VERSION LICENSE README-CLI.md CHANGELOG.md providers lib $to/
            cp app/ShortcutSheet.swift $to/app/
            cp docs/roles.json $to/docs/
            cp man/deploys.1 $to/man/
            cp integrations/hooks/pre-push $to/integrations/hooks/
            cp integrations/lib/post.sh $to/integrations/lib/
            install -Dm644 man/deploys.1 $out/share/man/man1/deploys.1
            patchShebangs $to
            makeWrapper $to/deploys $out/bin/deploys \
              --suffix PATH : ${lib.makeBinPath [ pkgs.jq pkgs.curl pkgs.perl pkgs.git ]}
            runHook postInstall
          '';
          meta = {
            description = "Lists what is not live yet on your hosts, and deploys it when you say so";
            homepage = "https://deploycenter.app";
            license = lib.licenses.mit;
            mainProgram = "deploys";
          };
        };
        default = deploys;
      });
    };
}
