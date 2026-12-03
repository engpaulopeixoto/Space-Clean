{
  lib,
  buildGo126Module,
}:

let
  fs = lib.fileset;
  goSource = f: f.hasExt "go" && !lib.hasSuffix "_test.go" f.name;
in
buildGo126Module {
  pname = "spaceclean";
  version =
    let
      line = lib.findFirst (lib.hasPrefix "VERSION=") (throw "spaceclean VERSION assignment not found") (
        lib.splitString "\n" (builtins.readFile ./spaceclean)
      );
    in
    builtins.head (builtins.match ''VERSION="([^"]+)"'' line);

  src = fs.toSource {
    root = ./.;
    fileset = fs.unions [
      ./go.mod
      ./go.sum
      # Go sources only; tests are not run (doCheck = false).
      (fs.fileFilter goSource ./cmd)
      (fs.fileFilter goSource ./internal)
      (fs.fileFilter (f: f.hasExt "sh") ./bin)
      ./lib
      ./spaceclean
      ./sc
      ./appfiles.json
    ];
  };

  vendorHash = "sha256-D0a6gaE6IEx6W881AMzjhi4ac88l3Lg73njz4WKJmW4=";

  subPackages = [
    "cmd/analyze"
    "cmd/status"
  ];
  ldflags = [
    "-s"
    "-w"
  ];
  doCheck = false;
  env.CGO_ENABLED = "0";
  # Space-Clean depends on macOS Bash 3.2 and BSD tools at runtime.
  dontPatchShebangs = true;

  postInstall = ''
    mkdir -p $out/share/spaceclean/bin $out/share/spaceclean/lib

    # Relocate compiled Go binaries to the expected internal helper paths
    mv $out/bin/analyze $out/share/spaceclean/bin/analyze-go
    mv $out/bin/status $out/share/spaceclean/bin/status-go

    # Copy scripts and library modules
    cp -r bin/*.sh $out/share/spaceclean/bin/
    cp -r lib/* $out/share/spaceclean/lib/
    cp spaceclean sc $out/share/spaceclean/
    mkdir -p $out/share/appfiles
    cp appfiles.json $out/share/appfiles/spaceclean.json
    chmod +x $out/share/spaceclean/spaceclean $out/share/spaceclean/sc $out/share/spaceclean/bin/*.sh

    # Pin SCRIPT_DIR so spaceclean reliably finds its lib and bin resources regardless of how it is invoked
    substituteInPlace $out/share/spaceclean/spaceclean \
      --replace-fail 'SCRIPT_DIR="$(dirname "$SCRIPT_PATH")"' "SCRIPT_DIR=\"$out/share/spaceclean\""

    # Symlink user-facing binaries into $out/bin
    ln -sf $out/share/spaceclean/spaceclean $out/bin/spaceclean
    ln -sf $out/share/spaceclean/sc $out/bin/sc
  '';

  meta = {
    description = "Deep clean and optimize your Mac";
    homepage = "https://github.com/engpaulopeixoto/Space-Clean";
    license = lib.licenses.gpl3Only;
    platforms = [
      "aarch64-darwin"
      "x86_64-darwin"
    ];
    mainProgram = "spaceclean";
  };
}
