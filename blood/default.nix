{ lib, stdenv, fetchurl, autoPatchelfHook, clang, git }:

let
  compiler = stdenv.mkDerivation rec {
    pname = "blood";
    version = "0.0.30";
    src = fetchurl {
      url = "https://github.com/anomalyco/blood/releases/download/v${version}/blood-${version}-linux-x86_64.tar.gz";
      hash = "sha256-Y0cJpd89zqC2kirW1IxCbP6SmH8UV8ShPmeKtJFc8as=";
    };
    sourceRoot = ".";
    nativeBuildInputs = [ autoPatchelfHook ];
    installPhase = ''
      mkdir -p $out/bin
      cp -r blood std-store $out/bin/
    '';
    meta.platforms = [ "x86_64-linux" ];
  };
in
stdenv.mkDerivation {
  pname = "piabrota-blood";
  version = "1";
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.fileFilter (f: f.hasExt "blood") ./.;
  };
  nativeBuildInputs = [ compiler clang ];
  buildPhase = ''
    export HOME=$TMPDIR
    blood check
    blood lint
    blood build --offline --release --opt z
  '';
  doCheck = true;
  nativeCheckInputs = [ git ];
  checkPhase = ''
    blood test
    exe=$PWD/piabrota
    mkdir -p fixture/hermes
    cd fixture
    printf 'é%.0s' {1..31000} >AGENTS.md
    test "$(GITHUB_ACTIONS= $exe context-size)" = 'WARN  AGENTS.md  31000 / 32000 (margin 2000)'
    rm AGENTS.md
    printf 'x%.0s' {1..32001} >hermes/SOUL.md
    status=0
    GITHUB_ACTIONS=true $exe context-size >actual || status=$?
    test "$status" = 1
    diff -u - actual <<'EXPECTED'
    FAIL  hermes/SOUL.md  32001 / 32000: Hermes drops the middle
    ::error file=hermes/SOUL.md::hermes/SOUL.md 32001 / 32000: Hermes drops the middle
    EXPECTED
    cd ..
  '';
  installPhase = ''
    install -Dm755 piabrota $out/bin/piabrota-blood
  '';
  passthru = { inherit compiler; };
  meta.mainProgram = "piabrota-blood";
}
