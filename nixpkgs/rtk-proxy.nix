{
  lib,
  stdenv,
  stdenvNoCC,
  fetchurl,
}:

# rtk-proxy: BUSL-1.1 release artifact separate from the Apache-2.0 rtk
# CLI (nixpkgs `rtk`, home-manager.nix). Foreground server on
# 127.0.0.1:8080; state lives in ~/Library/Application Support/rtk/
# llm-proxy/. rtk finds it via PATH (profile bin dir shared with rtk);
# it cannot sit next to rtk's immutable store path.
let
  # Release archives use Rust target triples, not nix system names.
  releaseTarget =
    {
      "aarch64-darwin" = "aarch64-apple-darwin";
      "x86_64-darwin" = "x86_64-apple-darwin";
    }
    .${stdenv.hostPlatform.system};
in
stdenvNoCC.mkDerivation rec {
  pname = "rtk-proxy";
  version = "1.2.0";

  src = fetchurl {
    url = "https://github.com/rtk-ai/rtk/releases/download/v${version}/rtk-proxy-${releaseTarget}.tar.gz";
    hash =
      {
        "aarch64-darwin" = "sha256-VLdeaNHB8rC+qmMnaC4vIVtAZOCmmyOz828vELs2lRI=";
        "x86_64-darwin" = "sha256-M0s3VaZF9/ZnRE8G0LXC5akKW87lcaZKA0xxgdIltPU=";
      }
      .${stdenv.hostPlatform.system};
  };

  # Flat tarball (no top-level dir): stdenv errors without an explicit
  # sourceRoot.
  sourceRoot = ".";

  installPhase = ''
    runHook preInstall
    install -Dm755 rtk-proxy $out/bin/rtk-proxy
    runHook postInstall
  '';

  meta = with lib; {
    description = "RTK local LLM API proxy daemon";
    homepage = "https://www.rtk-ai.app/docs/proxy/overview/";
    license = licenses.unfree; # BUSL-1.1
    platforms = [
      "aarch64-darwin"
      "x86_64-darwin"
    ];
    mainProgram = "rtk-proxy";
  };
}
