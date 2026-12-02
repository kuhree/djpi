{
  description = "DJI camera ingest station";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # The library the release effect is written with (herculesCI below);
    # nixbot runs it.
    nixbot = {
      url = "github:Mic92/nixbot";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      nixbot,
    }:
    let
      systems = [ "x86_64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs systems;

      # `0.<commit count>`. A tree with changes not committed has no count,
      # nor has a shallow clone: its version is the date of its last commit,
      # and it is never released.
      version =
        if self ? revCount then
          "0.${toString self.revCount}"
        else
          "0.0-${self.lastModifiedDate}${nixpkgs.lib.optionalString (self ? dirtyRev) "-dirty"}";

      # The branch whose builds are released, and the forge API its releases
      # are made with.
      releaseBranch = "main";
      repositoryApiUrl = "https://git.kuhree.com/api/v1/repos/kuhree.com/djpi";
    in
    {
      overlays.default = final: _prev: {
        djpi = final.callPackage ./nix/package.nix { inherit version; };
      };

      packages = forAllSystems (system: {
        default = nixpkgs.legacyPackages.${system}.callPackage ./nix/package.nix { inherit version; };
      });

      devShells = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          default = pkgs.mkShellNoCC {
            packages = [
              pkgs.gcc
              pkgs.git
              pkgs.go
              pkgs.nixfmt
              pkgs.shellcheck
            ];
          };
        }
      );

      # The module, running this flake's own build unless a host names another.
      nixosModules.default =
        { lib, pkgs, ... }:
        {
          imports = [ ./nix/module.nix ];
          services.djpi.package = lib.mkDefault (pkgs.callPackage ./nix/package.nix { inherit version; });
        };

      # The whole gate: nixbot builds each on every push and pull request.
      checks = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          evaluated = nixpkgs.lib.nixosSystem {
            inherit system;
            modules = [
              self.nixosModules.default
              {
                services.djpi.enable = true;
                services.djpi.auditOnCalendar = "weekly";
                system.stateVersion = "26.05";
              }
            ];
          };
        in
        {
          # The build, with every package's tests, the race detector and vet.
          package = self.packages.${system}.default;
          format =
            pkgs.runCommand "djpi-format"
              {
                nativeBuildInputs = [
                  pkgs.go
                  pkgs.nixfmt
                  pkgs.shellcheck
                ];
              }
              ''
                cd ${self}
                unformatted=$(gofmt -l cmd internal)
                if [ -n "$unformatted" ]; then
                  printf 'Go files require gofmt:\n%s\n' "$unformatted" >&2
                  exit 1
                fi
                find . -name '*.nix' -exec nixfmt --check {} +
                shellcheck scripts/*.sh
                shellcheck --shell=bash nix/publish-release.sh
                touch $out
              '';
          module = pkgs.writeText "djpi-module-evaluation.json" (
            builtins.toJSON {
              execStart = evaluated.config.systemd.services.djpi.serviceConfig.ExecStart;
              mountScript = evaluated.config.systemd.services."djpi-mount@".script;
              auditExecStart = evaluated.config.systemd.services.djpi-audit.serviceConfig.ExecStart;
              auditSchedule = evaluated.config.systemd.timers.djpi-audit.timerConfig.OnCalendar;
              auditTimeout = evaluated.config.systemd.services.djpi-audit.serviceConfig.TimeoutStartSec;
              udevRules = evaluated.config.services.udev.extraRules;
            }
          );
        }
      );

      # After a push to main has built and tested green, nixbot makes the
      # release `v<version>` on the forge, with its own token for it.
      herculesCI =
        { primaryRepo, ... }:
        let
          system = "x86_64-linux";
          pkgs = nixpkgs.legacyPackages.${system};
          inherit (nixbot.lib.effects { inherit pkgs; }) mkEffect runIf;
          publishRelease = pkgs.writeShellApplication {
            name = "publish-release";
            runtimeInputs = [
              pkgs.coreutils
              pkgs.curl
              pkgs.jq
            ];
            text = builtins.readFile ./nix/publish-release.sh;
          };
        in
        {
          # Only a push to main: nixbot runs these for a tag too, and each
          # release makes a tag. Elsewhere, and on a pull request, nixbot
          # only builds what the effect needs.
          onPush.default.outputs.effects.release =
            runIf (primaryRepo.branch or null == releaseBranch)
              (mkEffect {
                name = "release";
                lock = "release";
                secretsMap.forge.type = "GitToken";
                inputs = [ publishRelease ];
                # Naming the package makes the effect wait for its build and tests.
                effectScript = ''
                  FORGE_TOKEN=$(readSecretString forge .token)
                  export FORGE_TOKEN
                  echo "releasing ${self.packages.${system}.default}"
                  publish-release ${repositoryApiUrl} ${primaryRepo.rev} ${version}
                '';
              });
        };

      hydraJobs = {
        inherit (self) checks devShells packages;
      };
    };
}
