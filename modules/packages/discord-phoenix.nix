{
  inputs,
  lib,
  ...
}: {
  perSystem = {system, ...}: let
    pname = "discord-phoenix";
    version = "2.0.100825";

    pkgs = import inputs.nixpkgs {
      inherit system;
      config.allowUnfreePredicate = pkg: lib.getName pkg == pname;
    };

    # The build sunbird.tools pins for Linux x86-64 in web/discord.json's
    # `distros` (the same list install-discord.sh offers first), fetched
    # from Discord's own updater host. Sunbird's loaders are only verified
    # against this pin and its `previous`, so any other build risks hooks
    # that miss. The hash was verified against a downloaded copy.
    src = pkgs.fetchurl {
      url = "https://development.dl2.discordapp.net/distro/phoenix/development/linux/x64/${version}/full.distro";
      hash = "sha256-DXwvix5nLvluDtKT46Urf/IEvJfuE2pXh/3+V73aVAI=";
    };

    # Every non-glibc DT_NEEDED entry of every ELF in the 2.0.100825 tree
    # (readelf -d): the CEF module pulls the X11, glib, at-spi2 (atk and
    # atk-bridge ship in at-spi2-core), nss, cups, dbus, expat, gbm and udev
    # stack; the Rust runtime and media helpers pull libstdc++, libgcc_s,
    # alsa, pulse and xkbcommon. autoPatchelfHook searches only buildInputs
    # (plus the package's own output) to satisfy dependencies, and a plain
    # multi-output input exposes only its dev output there, so every
    # provider is passed through lib.getLib.
    buildInputs =
      map lib.getLib (
        with pkgs; [
          alsa-lib
          at-spi2-core
          cairo
          cups
          dbus
          expat
          glib
          libgbm
          libpulseaudio
          libxkbcommon
          nss
          nspr
          pango
          systemdLibs
          xorg.libX11
          xorg.libXcomposite
          xorg.libXdamage
          xorg.libXext
          xorg.libXfixes
          xorg.libXrandr
          xorg.libxcb
        ]
      )
      ++ [pkgs.libgcc pkgs.stdenv.cc.cc.lib];

    # This build ships no .note.dlopen sections, so the hook cannot see the
    # libraries Chromium loads by name at runtime: fontconfig, Wayland,
    # GL/EGL, PipeWire, VA-API, Xcursor and GPU info. appendRunpaths appends
    # their directories to every ELF's RPATH unconditionally. libvulkan.so.1
    # itself ships in the tree; NVIDIA's codec libraries and the Mesa Vulkan
    # ICDs are probed through dlopen and stay with the driver.
    appendRunpaths =
      map (p: "${lib.getLib p}/lib") (
        with pkgs; [
          fontconfig
          libGL
          pciutils
          pipewire
          libva
          wayland
          xorg.libXcursor
        ]
      );

    package = pkgs.stdenv.mkDerivation {
      inherit pname version;

      inherit src;

      # Nothing is compiled: the distro is a brotli-compressed tar whose
      # `files` member is the app. autoPatchelfHook rewrites the ELFs'
      # interpreter and RPATH; nothing else may change, so the loader's
      # sigscan keeps matching this build's bytes.
      nativeBuildInputs = [pkgs.brotli pkgs.autoPatchelfHook];

      inherit buildInputs appendRunpaths;

      dontBuild = true;

      # The binaries ship stripped; nothing in the output may be rewritten.
      dontStrip = true;

      unpackPhase = ''
        runHook preUnpack

        # The same unpack upstream's install-discord.sh does.
        mkdir distro
        brotli -dc $src | tar -x -C distro --strip-components=1 files
        cd distro

        runHook postUnpack
      '';

      installPhase = ''
        runHook preInstall

        mkdir -p $out
        cp -r bin lib share $out/
        cp discord-packaging.json DiscordDevelopment $out/

        runHook postInstall
      '';

      doInstallCheck = true;
      installCheckPhase = ''
        runHook preInstallCheck

        # Sunbird's loader activates only for /proc/self/exe basenames
        # discord-phoenix and DiscordDevelopment (crates/sigs CLIENTS), so
        # the executable must keep this name.
        test -f $out/bin/discord-phoenix
        test -f $out/DiscordDevelopment

        # The stock interpreter /lib64/ld-linux-x86-64.so.2 must be gone.
        interp=$(${pkgs.patchelf}/bin/patchelf --print-interpreter $out/bin/discord-phoenix)
        if test "$interp" = /lib64/ld-linux-x86-64.so.2; then
          echo "interpreter was not rewritten: $interp"
          exit 1
        fi

        # Every ELF's dynamic closure must resolve inside the store.
        # The read delimiter is the empty string, which read treats as
        # NUL. It cannot be spelled with single quotes here: inside the
        # indented string the escape already emits two quotes and a
        # lone one adds a third, which leaves a quote unmatched and
        # aborts the whole phase in bash's eval before any check runs.
        while IFS= read -r -d "" elf; do
          ${pkgs.patchelf}/bin/patchelf --print-interpreter "$elf" >/dev/null 2>&1 || continue
          miss=$(${pkgs.glibc}/bin/ldd "$elf" 2>/dev/null | ${pkgs.gnugrep}/bin/grep "not found" || true)
          if test -n "$miss"; then
            echo "unresolved libraries in $elf:"
            echo "$miss"
            exit 1
          fi
        done < <(${pkgs.findutils}/bin/find $out -type f -print0)

        runHook postInstallCheck
      '';

      meta = {
        description = "Discord Phoenix (native Rust client), Nix-patched and pinned to the build Sunbird supports";
        longDescription = ''
          Discord Phoenix is Discord's native Rust client (alpha). This
          packages the build sunbird.tools pins for Linux x86-64
          (2.0.100825, the one its loaders are verified against), unpacked
          from Discord's own updater package and patched for Nix: the ELF
          interpreter and RPATHs point into the store, so the client runs
          without an FHS environment, appimage-run or the imperative
          install-discord.sh, whose stock build cannot load on NixOS (no
          /lib64/ld-linux-x86-64.so.2 and no system libraries).

          It is a client for Sunbird (the sunbird package), which preloads
          its libphoenix.so through LD_PRELOAD, and it is not compatible
          with the Electron-based discord package in nixpkgs, which is a
          different client. The executable keeps the basename
          discord-phoenix because Sunbird's loader claims only that name.

          The integrated build ships its updater disabled ("updates only
          inside an Electron install"), so it stays on the pinned build;
          updates land by rebuilding this package, which bumps the pin to
          the one sunbird.tools publishes. Discord's data lives in
          ''${XDG_DATA_HOME:-~/.local/share}/discord-phoenix, outside the
          store.
        '';
        homepage = "https://sunbird.tools";
        license = lib.licenses.unfree;
        sourceProvenance = with lib.sourceTypes; [binaryNativeCode];
        mainProgram = pname;
        platforms = ["x86_64-linux"];
      };
    };
  in {
    # Guarded at the export so unsupported systems fail lazily, with this
    # package's own message, before the nixpkgs import is forced.
    packages.discord-phoenix =
      if system == "x86_64-linux"
      then package
      else throw "discord-phoenix: unsupported system ${system} (supported: x86_64-linux)";
  };
}
