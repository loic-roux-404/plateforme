# Windmill CLI (`wmill`).
#
# Not in nixpkgs. Upstream ships it only as the npm package `windmill-cli`: a
# prebuilt, esbuild-bundled esm/main.js plus a few external runtime deps. The
# published tarball has no lockfile, so buildNpmPackage cannot fetch them; each
# dep tarball is fetched explicitly and laid out in node_modules below.
# `svelte` (optionalDependency, only `wmill app` svelte bundling) is omitted.
{
  lib,
  stdenvNoCC,
  fetchurl,
  nodejs,
  makeWrapper,
}:

let
  version = "1.913.0";
  esbuildVersion = "0.28.2";

  esbuildPlatforms = {
    aarch64-darwin = "darwin-arm64";
    x86_64-darwin = "darwin-x64";
    aarch64-linux = "linux-arm64";
    x86_64-linux = "linux-x64";
  };
  esbuildPlatform =
    esbuildPlatforms.${stdenvNoCC.hostPlatform.system}
      or (throw "windmill-cli: no esbuild binary for ${stdenvNoCC.hostPlatform.system}");

  # @esbuild/<platform> tarball hashes, one per system in esbuildPlatforms.
  esbuildBinaryHashes = {
    darwin-arm64 = "0ajsrxn9kn8w56bvris94zvv7k45flkgydhdn99482a9jzhcv00r";
    darwin-x64 = "0mfv4ygi1saldl2klr0sqpz9yis202zw7v3gyc6wrwmajnlagdmb";
    linux-x64 = "1xl88jw4szr62xmxcqfyd0bwq4v1falwrma7fvmgkc5a6cibnwwm";
    linux-arm64 = "15hmjgnaf0k4y1qai4v0x1kr5gl7a46w3c92xz8xpx9y3njbyvd9";
  };

  npmTarball =
    name: v: sha256:
    fetchurl {
      url = "https://registry.npmjs.org/${name}/-/${baseNameOf name}-${v}.tgz";
      inherit sha256;
    };

  # windmill-parser-wasm-* as pinned by windmill-cli's dependencies.
  wasmParsers = {
    windmill-parser-wasm-asset = {
      version = "1.830.0";
      sha256 = "1513mqlpkk27wbnvw9lbq8sx34v1ia0qmcxix1n60kdc0kfd950p";
    };
    windmill-parser-wasm-csharp = {
      version = "1.880.1";
      sha256 = "05xfy7r56xxbisvf0y3h5jda1a2ylhj5rz0yxax7q519pjkbi2d0";
    };
    windmill-parser-wasm-go = {
      version = "1.761.0";
      sha256 = "1k0fabqsk9isgg1irfd0ffpvw6iq48yfxf28jkza59g07sml687w";
    };
    windmill-parser-wasm-java = {
      version = "1.510.1";
      sha256 = "0archf4vb0c9jqv1wds7csnqsmz9bnr8rqqr6543rlzjdmjp75hs";
    };
    windmill-parser-wasm-nu = {
      version = "1.510.1";
      sha256 = "1i3c5vwlv6qy8b9jsanvrvhrfw9vp3sg7brpinmnwc2sagl703x8";
    };
    windmill-parser-wasm-php = {
      version = "1.647.1";
      sha256 = "0cmwm1vn36jp78i6xh9s09fbi56b751nsyz8q0wxix8qc1big23w";
    };
    windmill-parser-wasm-py = {
      version = "1.830.0";
      sha256 = "1zgsbb9xjzcpwzbvh9nym8qf4z9h6dy3g4z1vbw50z28qk4z5lxn";
    };
    windmill-parser-wasm-py-imports = {
      version = "1.830.0";
      sha256 = "0326h1ny8ii3k2waq8ymf1ih92l820426cwrrnkfvvcrclzi41v9";
    };
    windmill-parser-wasm-r = {
      version = "1.668.1";
      sha256 = "05jb4qabykm5r1zggchk0w8s4il46drslk9m53nd30kwsz4hggjh";
    };
    windmill-parser-wasm-regex = {
      version = "1.764.0";
      sha256 = "08bwhr2r7ahvgvf3m6qcq7arw74zcpqb7wrkdcmd9sjgdhgg32pv";
    };
    windmill-parser-wasm-ruby = {
      version = "1.526.1";
      sha256 = "0r0rmsvfswkgvzzyn959mdp56fqrhfyx9ab0l44xhi4js4aax49f";
    };
    windmill-parser-wasm-rust = {
      version = "1.647.1";
      sha256 = "1j3qsz9s9dc5qz5bhk0xa91811snlwzx99vfrv7805nkqgy8slsc";
    };
    windmill-parser-wasm-ts = {
      version = "1.880.1";
      sha256 = "1xw9h8r4w6i3mikf73bz6lm3rdlnzwj7g6w79nk7i17g1hffma62";
    };
    windmill-parser-wasm-yaml = {
      version = "1.770.0";
      sha256 = "07dja9w92z6vx9771i867ynkvx29lsnsrci46c4cgqrszigcz8qq";
    };
  };

  wasmDepLines = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (
      name: v: "dep ${lib.escapeShellArg name} ${npmTarball name v.version v.sha256}"
    ) wasmParsers
  );
in
stdenvNoCC.mkDerivation {
  pname = "windmill-cli";
  inherit version;

  src = npmTarball "windmill-cli" version "09nbynaz8bvig94w4ciqz7a0dz0kx8mq8ywmx4fz3yfh5n21yn2i";

  nativeBuildInputs = [ makeWrapper ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    pkg=$out/lib/node_modules/windmill-cli
    mkdir -p "$pkg"
    cp -r . "$pkg/"

    # Lay the external deps out where the bundle resolves them from esm/main.js.
    dep() {
      mkdir -p "$pkg/node_modules/$1"
      tar xzf "$2" --strip-components=1 -C "$pkg/node_modules/$1"
    }

    dep esbuild ${
      npmTarball "esbuild" esbuildVersion "124sjlciwz2zhjkw6ivbdd4ipi5yqxwsb8kvwx8dqyjw4d6gjig0"
    }
    dep ${lib.escapeShellArg "@esbuild/${esbuildPlatform}"} ${
      npmTarball "@esbuild/${esbuildPlatform}" esbuildVersion esbuildBinaryHashes.${esbuildPlatform}
    }

    ${wasmDepLines}

    mkdir -p $out/bin
    makeWrapper ${nodejs}/bin/node $out/bin/wmill --add-flags "$pkg/esm/main.js"

    runHook postInstall
  '';

  meta = {
    description = "Command-line interface for Windmill";
    homepage = "https://github.com/windmill-labs/windmill/tree/main/cli";
    license = lib.licenses.asl20;
    mainProgram = "wmill";
    platforms = lib.attrNames esbuildPlatforms;
  };
}
