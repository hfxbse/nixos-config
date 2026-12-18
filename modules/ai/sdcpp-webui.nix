{
  fetchFromGitHub,
  fetchPnpmDeps,
  nodejs,
  pnpmConfigHook,
  pnpm,
  stdenv,
  ...
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "sdcpp-webui";
  version = "2026-12-17";

  src = fetchFromGitHub {
    owner = "leejet";
    repo = "sdcpp-webui";
    rev = "bda72319b77e02ebd24efe4904787475a2916a3e";
    hash = "sha256-HMdVw7b+bOnsRV9FJjko0qW8k6Ep5K+ri+nwCFB707A=";
  };

  nativeBuildInputs = [
    nodejs
    pnpmConfigHook
    pnpm
  ];

  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    fetcherVersion = 4;
    hash =
      if stdenv.hostPlatform.isDarwin then
        "sha256-bb1+Wo/Im1TDU3pt165yTADQjgoQGtIiEKxBsbEZBDg="
      else
        "sha256-jJhUbEKYIWE4Fig/eUcYzeHkcQjyCBNxIPqdbOMoPSI=";
  };

  buildPhase = ''
    runHook preBuild

    pnpm build
    pnpm build:header

    runHook postBuild
  '';

  installPhase = ''
    cp -r dist/ $out/;
  '';
})
