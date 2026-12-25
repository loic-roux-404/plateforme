{
  lib,
  stdenv,
  python3,
  makeWrapper,
}:

# T3 one-time pairing-token page (nixos/t3code.nix user service). Flask +
# waitress from nixpkgs: pure Python, cached, nothing to compile on the prod
# node. HTML/CSS/JS ship as local static files — the page loads no remote
# scripts or styles (CSP default-src 'self'). checkPhase runs the unit tests.
let
  pythonEnv = python3.withPackages (
    ps: with ps; [
      flask
      waitress
    ]
  );
in
stdenv.mkDerivation {
  pname = "t3-pairing-ui";
  version = "1.0.0";

  src = ./t3-pairing-ui;

  nativeBuildInputs = [
    makeWrapper
    pythonEnv
  ];

  dontConfigure = true;
  dontBuild = true;

  doCheck = true;
  checkPhase = ''
    runHook preCheck
    python3 -m unittest discover -v
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p $out/lib/t3-pairing-ui $out/bin
    cp app.py $out/lib/t3-pairing-ui/
    cp -r static $out/lib/t3-pairing-ui/
    makeWrapper ${pythonEnv}/bin/python3 $out/bin/t3-pairing-ui \
      --add-flags "$out/lib/t3-pairing-ui/app.py"

    runHook postInstall
  '';

  meta = {
    description = "T3 Code one-time pairing-token page (ops-only mesh UI)";
    mainProgram = "t3-pairing-ui";
    license = lib.licenses.mit;
    platforms = lib.platforms.unix;
  };
}
