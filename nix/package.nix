{
  buildGoModule,
  lib,
  # `0.<commit count>`, from the flake.
  version,
}:
buildGoModule {
  pname = "djpi";
  inherit version;

  src = lib.fileset.toSource {
    root = ../.;
    fileset = lib.fileset.unions [
      ../go.mod
      ../go.sum
      ../cmd
      ../internal
    ];
  };
  vendorHash = "sha256-eJG52DOyg7Fxm8BtReL+9JEHOYXDDhovJC1b2bRDztE=";

  subPackages = [ "cmd/djpi" ];
  ldflags = [
    "-s"
    "-w"
    "-X main.version=${version}"
  ];

  # Every package's tests, not only the command's: also with the race
  # detector, and `go vet`.
  checkPhase = ''
    runHook preCheck
    go vet ./...
    go test ./...
    go test -race ./...
    runHook postCheck
  '';

  postInstall = ''
    install -Dm644 ${../THIRD_PARTY_NOTICES.md} \
      $out/share/doc/djpi/THIRD_PARTY_NOTICES.md
  '';

  meta = {
    description = "Always-running, non-destructive DJI camera ingest station";
    homepage = "https://git.kuhree.com/kuhree.com/djpi";
    license = lib.licenses.mit;
    mainProgram = "djpi";
    platforms = [ "x86_64-linux" ];
  };
}
