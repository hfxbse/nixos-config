final: prev: {
  stable-diffusion-cpp = prev.stable-diffusion-cpp.overrideAttrs (
    finalAttrs: prevAttrs: rec {
      version = "master-1221-9e2415c";

      src = prev.fetchFromGitHub {
        owner = "leejet";
        repo = "stable-diffusion.cpp";
        tag = version;
        hash = "sha256-2znkgNeEzJIdlzMTsGGdOrsRNycnzqxzsl+QhHYxaSU=";
        fetchSubmodules = true;
      };

      cmakeFlags = prevAttrs.cmakeFlags ++ [
        "-DSDCPP_BUILD_VERSION=${version}"
      ];

      # Use prebuild frontend
      patchPhase = ''
        cp -r ${final.sdcpp-webui} examples/server/frontend/dist
      '';

      meta.mainProgram = "sd-server";
    }
  );
}
