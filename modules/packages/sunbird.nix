{
  inputs,
  lib,
  ...
}: {
  perSystem = {
    config,
    system,
    ...
  }: let
    pname = "sunbird";
    version = "0.8.8";

    pkgs = import inputs.nixpkgs {inherit system;};

    # Sunbird is an existing Lumina package. Discord Phoenix is the runtime
    # dependency the launcher resolves at start; pkgs.discord is a different
    # client and never satisfies it. Hand discordPhoenix (the Lumina
    # discord-phoenix package) in to pin that resolution to the Nix-patched
    # client: its bin sits at the head of the launcher's PATH, ahead of any
    # leftover imperative install in ~/.local/opt.
    mkSunbird = {discordPhoenix ? null}: let
      runtimePath = lib.makeBinPath (
        [pkgs.coreutils pkgs.gnugrep]
        ++ lib.optionals (discordPhoenix != null) [discordPhoenix]
      );

      # Sunbird's prebuilt Linux loader (libphoenix.so, crates/loader in
      # sunbird-tools/sunbird). It is a cdylib needing only glibc, whose
      # constructor hooks Desktop Phoenix when preloaded into it. Upstream's
      # launcher downloads the rolling file from assets.sunbird.tools and
      # checks it against version.json's CRC-32; the v0.8.8 GitHub release
      # asset is byte-identical to the site's copy, so the immutable release
      # URL is pinned here with a SHA-256 instead.
      loader = pkgs.fetchurl {
        url = "https://github.com/sunbird-tools/sunbird/releases/download/v${version}/libphoenix-linux-x86_64.so";
        hash = "sha256-QgFrbj4eVytz9mU1rEaR+pLJOy29z207FOHxjli40Iw=";
      };
    in
      pkgs.stdenv.mkDerivation {
        inherit pname version;

        # Nothing is compiled: the loader is prebuilt and the launcher and
        # desktop entries are generated below. Discord Phoenix itself is not
        # bundled; the launcher resolves it at runtime.
        dontUnpack = true;
        dontBuild = true;

        # The loader ships stripped already; nothing in the output may be
        # rewritten.
        dontStrip = true;

        installPhase = ''
          runHook preInstall

          install -Dm444 ${loader} $out/lib/libphoenix.so

          mkdir -p $out/bin
          cat > $out/bin/sunbird <<EOF
          #!${pkgs.bash}/bin/bash
          # Sunbird launcher for Discord Phoenix: preloads the pinned
          # libphoenix.so through LD_PRELOAD, the same mechanism upstream's
          # launcher uses, minus its runtime self-updates. Loader updates land
          # by rebuilding this package; nothing is fetched at runtime.
          set -euo pipefail
          export PATH="${runtimePath}:\$PATH"

          loader="$out/lib/libphoenix.so"

          # --no-runtime and --gate-only (either spelling) start Phoenix past
          # its access gate without the plugin runtime, which the loader reads
          # from SUNBIRD_GATE_ONLY.
          while [ "\''${1:-}" = --no-runtime ] || [ "\''${1:-}" = --gate-only ]; do
            export SUNBIRD_GATE_ONLY=1
            shift
          done

          # SUNBIRD_DISCORD overrides the target executable. Otherwise Phoenix
          # is looked up on PATH, then in the folder upstream's
          # install-discord.sh uses.
          discord="\''${SUNBIRD_DISCORD:-}"
          if [ -z "\$discord" ]; then
            if command -v discord-phoenix >/dev/null 2>&1; then
              discord="\$(command -v discord-phoenix)"
            elif command -v DiscordDevelopment >/dev/null 2>&1; then
              discord="\$(command -v DiscordDevelopment)"
            elif [ -f "\$HOME/.local/opt/discord-phoenix/bin/discord-phoenix" ]; then
              discord="\$HOME/.local/opt/discord-phoenix/bin/discord-phoenix"
            elif [ -f "\$HOME/.local/opt/discord-phoenix/bin/DiscordDevelopment" ]; then
              discord="\$HOME/.local/opt/discord-phoenix/bin/DiscordDevelopment"
            else
              echo "sunbird: no Discord Phoenix executable found" >&2
              echo "sunbird: set SUNBIRD_DISCORD, install the discord-phoenix package from Lumina, or install Discord Phoenix (https://sunbird.tools)" >&2
              exit 1
            fi
          fi

          # A stock Phoenix build (upstream's install-discord.sh) cannot start
          # on NixOS: its interpreter /lib64/ld-linux-x86-64.so.2 does not
          # exist there, so exec fails with a misleading "No such file or
          # directory". Nix store paths always have their interpreter
          # rewritten, so only stock builds are probed for it.
          stock=1
          case "\$discord" in /nix/store/*) stock= ;; esac
          if [ -n "\$stock" ] && [ ! -e /lib64/ld-linux-x86-64.so.2 ] && grep -aqm1 '/lib64/ld-linux-x86-64.so.2' "\$discord" 2>/dev/null; then
            echo "sunbird: \$discord is a stock ELF asking for /lib64/ld-linux-x86-64.so.2, which NixOS does not provide" >&2
            echo "sunbird: run the discord-phoenix package from Lumina, or point SUNBIRD_DISCORD at it" >&2
            exit 1
          fi

          # Phoenix hands a second launch to its running instance, so one that
          # started without the loader is stopped first, as upstream's launcher
          # does before the same preload.
          pids=""
          sunbirdRunning=""
          for procExe in /proc/[0-9]*/exe; do
            [ "\$(readlink "\$procExe" 2>/dev/null)" = "\$(readlink -f "\$discord")" ] || continue
            procDir="\''${procExe%/exe}"
            pids="\$pids \''${procDir#/proc/}"
            grep -q libphoenix "\$procDir/maps" 2>/dev/null && sunbirdRunning=1
          done
          if [ -n "\$pids" ] && [ -z "\$sunbirdRunning" ]; then
            kill \$pids 2>/dev/null || true
            for _ in 1 2 3 4 5 6 7 8 9 10; do
              alive=""
              for pid in \$pids; do
                kill -0 "\$pid" 2>/dev/null && alive=1
              done
              [ -z "\$alive" ] && break
              sleep 0.5
            done
          fi

          echo "sunbird: starting Discord Phoenix: \$discord" >&2
          export LD_LIBRARY_PATH="${lib.getLib pkgs.curl}/lib\''${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
          export LD_PRELOAD="\$loader\''${LD_PRELOAD:+:\$LD_PRELOAD}"
          exec "\$discord" "\$@"
          EOF
          chmod +x $out/bin/sunbird

          mkdir -p $out/share/applications
          cat > $out/share/applications/sunbird.desktop <<EOF
          [Desktop Entry]
          Type=Application
          Name=Sunbird
          Comment=Discord Phoenix with Sunbird
          Exec=$out/bin/sunbird %U
          Icon=com.discord.libdiscord
          StartupWMClass=com.discord.libdiscord
          Terminal=false
          Categories=Network;InstantMessaging;
          MimeType=x-scheme-handler/discord;
          EOF
          cat > $out/share/applications/sunbird-gate-only.desktop <<EOF
          [Desktop Entry]
          Type=Application
          Name=Sunbird (access gate only)
          Comment=Discord Phoenix past the access gate, without plugins
          Exec=$out/bin/sunbird --gate-only %U
          Icon=com.discord.libdiscord
          StartupWMClass=com.discord.libdiscord
          Terminal=false
          Categories=Network;InstantMessaging;
          MimeType=x-scheme-handler/discord;
          EOF

          runHook postInstall
        '';

        doInstallCheck = true;
        installCheckPhase = ''
          runHook preInstallCheck

          # The loader must be an x86-64 shared object and the launcher must be
          # valid bash.
          readelf -h $out/lib/libphoenix.so | grep -q 'Machine:.*X86-64'
          ${pkgs.bash}/bin/bash -n $out/bin/sunbird

          export HOME="$(mktemp -d)"
          ${
            if discordPhoenix == null
            then ''
              # Without SUNBIRD_DISCORD, a PATH hit, or upstream's user install,
              # the launcher must fail with guidance instead of exec'ing
              # something.
              if $out/bin/sunbird >"$HOME/sunbird-check.log" 2>&1; then
                echo "sunbird launcher unexpectedly succeeded without Discord Phoenix"
                cat "$HOME/sunbird-check.log"
                exit 1
              fi
              grep -q "no Discord Phoenix executable found" "$HOME/sunbird-check.log"
            ''
            else ''
              # The bound client must be what the launcher's PATH resolves to.
              resolved=$(PATH="${runtimePath}:$PATH" command -v discord-phoenix)
              test "$resolved" = "${discordPhoenix}/bin/discord-phoenix"
            ''
          }

          # The SUNBIRD_DISCORD override must resolve, preload the loader and
          # exec the target. The gate-only flag must be consumed, not passed.
          SUNBIRD_DISCORD=${pkgs.coreutils}/bin/true $out/bin/sunbird --gate-only
          runHook postInstallCheck
        '';

        meta = {
          description = "Sunbird plugin runtime for Discord Phoenix, preloaded through a declarative launcher";
          longDescription = ''
            Sunbird is a client modification and plugin platform for Discord
            Phoenix, Discord's native Rust client. This package ships the
            prebuilt Linux loader (libphoenix.so, EUPL-1.2, from
            sunbird-tools/sunbird) and a launcher that starts Discord Phoenix
            with the loader set through LD_PRELOAD, plus desktop entries.

            It targets Discord Phoenix only and is not compatible with the
            Electron-based discord package in nixpkgs: the loader hooks
            Phoenix's native internals (access gate, GPUI runtime, HTTP
            transport) and does nothing in other processes. Phoenix itself is
            not bundled; the launcher resolves it from SUNBIRD_DISCORD, PATH or
            upstream's user install folder, so this package neither bundles nor
            replaces any Discord package. The sunbird-with-phoenix package
            binds the discord-phoenix package into the launcher's PATH so the
            Nix-patched client is always the one started.

            The loader is updated only by rebuilding this package. Upstream's
            runtime self-updates, plugin downloads (into
            ''${LIBDISCORD_DATA_DIR:-''${XDG_DATA_HOME:-~/.local/share}/discord-phoenix}/sunbird)
            and the Updater tab staging of Discord builds stay out of Nix's
            way.
          '';
          homepage = "https://sunbird.tools";
          changelog = "https://github.com/sunbird-tools/sunbird/releases/tag/v${version}";
          license = lib.licenses.eupl12;
          sourceProvenance = with lib.sourceTypes; [binaryNativeCode];
          mainProgram = pname;
          platforms = ["x86_64-linux"];
        };
      };
  in {
    # Guarded at the export so unsupported systems fail lazily, with this
    # package's own message, before the nixpkgs import is forced.
    packages.sunbird =
      if system == "x86_64-linux"
      then mkSunbird {}
      else throw "sunbird: unsupported system ${system} (supported: x86_64-linux)";

    # The explicit binding to the Nix-patched Discord Phoenix client.
    packages.sunbird-with-phoenix =
      if system == "x86_64-linux"
      then mkSunbird {discordPhoenix = config.packages.discord-phoenix;}
      else throw "sunbird-with-phoenix: unsupported system ${system} (supported: x86_64-linux)";
  };
}
