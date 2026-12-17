{
  flake.nixosModules.winboat = {
    config,
    lib,
    pkgs,
    ...
  }: let
    cfg = config.lumina.winboat;
  in {
    options.lumina.winboat = {
      enable = lib.mkEnableOption "the host requirements for WinBoat";

      users = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        example = ["alice"];
        description = ''
          Users allowed to run WinBoat without sudo. Each user is added to the
          Docker group required by WinBoat's Docker integration.
        '';
      };

      freerdpPackage = lib.mkOption {
        type = lib.types.package;
        default = pkgs.freerdp;
        defaultText = lib.literalExpression "pkgs.freerdp";
        description = ''
          FreeRDP package exposed to WinBoat. The selected package must be
          FreeRDP 3.x and include sound support, as required by WinBoat.
        '';
      };

      loadKvmModule = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Load the x86 KVM vendor modules needed to expose /dev/kvm.
          Virtualization must still be enabled in the system firmware.
        '';
      };
    };

    config = lib.mkIf cfg.enable {
      assertions = [
        {
          assertion = pkgs.stdenv.hostPlatform.isLinux && pkgs.stdenv.hostPlatform.isx86_64;
          message = "lumina.winboat is supported on x86_64-linux only.";
        }
      ];

      virtualisation.docker.enable = lib.mkIf (pkgs.stdenv.hostPlatform.isLinux && pkgs.stdenv.hostPlatform.isx86_64) (lib.mkDefault true);

      users.groups.docker.members = lib.mkIf (pkgs.stdenv.hostPlatform.isLinux && pkgs.stdenv.hostPlatform.isx86_64) cfg.users;

      environment.systemPackages = lib.mkIf (pkgs.stdenv.hostPlatform.isLinux && pkgs.stdenv.hostPlatform.isx86_64) [cfg.freerdpPackage];

      boot.kernelModules = lib.mkIf (pkgs.stdenv.hostPlatform.isLinux && pkgs.stdenv.hostPlatform.isx86_64 && cfg.loadKvmModule) ["kvm-intel" "kvm-amd"];
    };
  };
}
