{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
  nodejs_22,
}:

buildNpmPackage {
  pname = "trail-code";

  # trailhq/Trail-Code (formerly nanonets/graft). No git tags/releases: the
  # CLI is published to npm as @trailhq/trail-code from the main branch, so
  # pin the branch commit. package.json at this rev self-reports version
  # 0.31.0 under the internal name @nanonets/graft.
  version = "0.31.0";

  src = fetchFromGitHub {
    owner = "trailhq";
    repo = "Trail-Code";
    rev = "66c3e55a72e2894670ec3c1063264cfdc9c26b0b";
    hash = "sha256-9p/ezKS94+8w9UjOdiZ+D+BecDLjJjRzWCeNc/jDJo8=";
  };

  # Fixed-output dep prefetch driven by the repo's package-lock.json
  # (prefetch-npm-deps at the pinned rev).
  npmDepsHash = "sha256-wH+0Yl+QhTE15cHfynZJKdIT1w8KmOHiDIqUM9PCwaw=";

  nodejs = nodejs_22; # engines: ^20.16.0 || >=22.3.0

  # `npm rebuild` would run tree-sitter's install.js, which downloads a CLI
  # binary from GitHub (network in the sandbox, TLS fails, and the build never
  # uses it: the depth tier loads the committed wasm grammars, esbuild gets its
  # platform binary from the lockfile's optional deps).
  npmRebuildFlags = [ "--ignore-scripts" ];

  # Upstream `prepare` runs `node scripts/stamp-telemetry-key.mjs` (writes an
  # anonymous-usage key; env/network-dependent) and, in a clone,
  # `node scripts/contributor-nudge.mjs` (prints a community-chat nudge).
  # `build` alone produces dist/.
  postPatch = ''
    substituteInPlace package.json \
      --replace-fail \
        '"prepare": "npm run build && node scripts/stamp-telemetry-key.mjs && node scripts/contributor-nudge.mjs"' \
        '"prepare": "npm run build"'
  '';

  # Upstream build pipeline, all resolved from the lockfile (no network):
  #   tsc (CLI) + viewer bundle (esbuild) + vendored tree-sitter wasm grammars
  # (the `built:` grammars are precompiled and committed in src/graph/grammars).
  npmBuildScript = "build";

  # Tests drive tree-sitter parser fixtures; not needed for the CLI package.
  doCheck = false;

  # The published npm name (@trailhq/trail-code) installs the CLI as `trail`;
  # the source branch still exposes the bin as `graft`. Provide both so
  # `trail init --agents claude` works as documented on trailhq.com.
  postInstall = ''
    ln -s $out/bin/graft $out/bin/trail
  '';

  meta = with lib; {
    description = "Shared memory for coding agents: repo code map, team learnings and decisions, synced through git";
    homepage = "https://trailhq.com/trail-code";
    changelog = "https://github.com/trailhq/Trail-Code/blob/main/CHANGELOG.md";
    license = licenses.mit;
    mainProgram = "trail";
    platforms = platforms.unix;
  };
}
