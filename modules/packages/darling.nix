{
  inputs,
  lib,
  ...
}: {
  perSystem = {system, ...}: let
    pname = "darling";
    version = "unstable-2026-12-03";
    rev = "1afb443bc60b6fdcc67ec8afbbdad891d7226462";

    pkgs = import inputs.nixpkgs {inherit system;};
    stdenv = pkgs.clangStdenv;

    icuData = pkgs.fetchurl {
      url = "https://github.com/unicode-org/icu/releases/download/release-78.1/icu4c-78.1-data-bin-l.zip";
      hash = "sha256-D3sD6IdZsEsNjjsn76XM1tAdL3oDNI4N6TFwBKwWf1E=";
    };

    wrappedLibs = with pkgs; [
      freetype
      libjpeg
      libpng
      libtiff
      giflib
      libX11
      libXext
      libXrandr
      libXcursor
      libXi
      libxkbfile
      cairo
      libglvnd
      fontconfig
      dbus
      libGLU
      fuse3
      ffmpeg
      pulseaudio
    ];

    ccWrapperBypass =
      pkgs.runCommandWith {
        inherit stdenv;
        name = "darling-cc-wrapper-bypass";
        runLocal = false;
        derivationArgs = {
          template = pkgs.writeShellScript "darling-cc-wrapper-template" ''
            for ((i = 1; i <= $#; i++)); do
              j=$((i + 1))
              if [[ "''${!i}" == "-target" && "''${!j}" == *"darwin"* ]]; then
                exec @unwrapped@ "$@" $NIX_CFLAGS_COMPILE
              fi
            done
            exec @wrapped@ "$@"
          '';
        };
      } ''
        mkdir -p "$out/bin"

        unwrapped="${stdenv.cc.cc}/bin/$CC" wrapped="${stdenv.cc}/bin/$CC" \
          substituteAll "$template" "$out/bin/$CC"
        unwrapped="${stdenv.cc.cc}/bin/$CXX" wrapped="${stdenv.cc}/bin/$CXX" \
          substituteAll "$template" "$out/bin/$CXX"

        chmod +x "$out/bin/$CC" "$out/bin/$CXX"
      '';
  in {
    packages.darling = stdenv.mkDerivation {
      inherit pname version;

      src = pkgs.fetchFromGitHub {
        owner = "darlinghq";
        repo = "darling";
        inherit rev;
        fetchSubmodules = true;
        hash = "sha256-SzHU1K05DwF3ojTPEnnrpaJ052iZMKNRIqQs0FbqbQI=";
        postFetch = ''
          rm -r $out/src/external/openjdk/test
          rm -r $out/src/external/libmalloc/tests
          rm -r $out/src/external/libarchive/libarchive/tar/test
        '';
      };

      outputs = ["out" "sdk"];

      patches = [
        ../../patches/darling/fuse3.patch
        ../../patches/darling/host-test-headers.patch
        ../../patches/darling/mslc-include-without-metal.patch
        ../../patches/darling/cametal-layer-dynamic-stub.patch
        ../../patches/darling/cctools-ld64-vla-clang21.patch
      ];

      nativeBuildInputs = with pkgs; [
        bison
        ccWrapperBypass
        cmake
        coreutils
        flex
        makeWrapper
        ninja
        pkg-config
        python3
        unzip
        xz
      ];

      buildInputs =
        wrappedLibs
        ++ [
          pkgs.fuse3.dev
          pkgs.libbsd
          pkgs.libxml2
          pkgs.openssl
          stdenv.cc.libc.linuxHeaders
          pkgs.systemdMinimal
        ];

      dontFixCmake = true;
      dontPatchShebangs = true;
      dontCheckForBrokenSymlinks = true;
      cmakeBuildType = " ";

      postPatch = ''
        chmod +x src/external/bootstrap_cmds/migcom.tproj/mig.sh

        substituteInPlace src/external/bootstrap_cmds/CMakeLists.txt \
          --replace-warn "/bin/chmod" "${pkgs.coreutils}/bin/chmod"

        substituteInPlace src/startup/CMakeLists.txt \
          --replace-warn SETUID ""

        substituteInPlace src/external/basic_cmds/CMakeLists.txt \
          --replace-warn SETGID ""

        patchShebangs \
          src/external/bootstrap_cmds/migcom.tproj/mig.sh \
          src/external/darlingserver/scripts \
          src/external/darlingserver/tests/host \
          src/external/openssl_certificates/scripts

        substituteInPlace src/frameworks/CoreServices/CMakeLists.txt \
          --replace-warn 'if (NOT DARLING_OS_PRODUCT_VERSION OR NOT DARLING_OS_BUILD_VERSION)' \
                         'if (NOT DARLING_OS_PRODUCT_VERSION)
          set(DARLING_OS_PRODUCT_VERSION "26.4")
        endif()
        if (NOT DARLING_OS_BUILD_VERSION)
          set(DARLING_OS_BUILD_VERSION "25E246")
        endif()
        if (FALSE)'

        substituteInPlace CMakeLists.txt \
          --replace-warn "enable_testing()" ""

        echo "exit 0" > tools/shutdown-user.sh

        unzip -p ${icuData} icudt78l.dat \
          | xz -9e -T0 -c > src/external/icu/darling/data/icudt78l.dat.xz
      '';

      cmakeFlags = [
        "-DCOMPILE_PY2_BYTECODE=OFF"
        "-DDARLING_ARCHS=x86_64"
        "-DDARLINGSERVER_XDG_USER_DIR_CMD=${pkgs.xdg-user-dirs}/bin/xdg-user-dir"
      ];

      env.NIX_CFLAGS_COMPILE = "-Wno-macro-redefined -Wno-unused-command-line-argument";
      env.LD_LIBRARY_PATH = lib.makeLibraryPath wrappedLibs;

      postInstall = ''
        mkdir -p $sdk

        sdkDir=$(readlink -f ../Developer)

        while read -r path; do
          dst="$sdk/Developer/''${path#$sdkDir}"

          if [[ -L "$path" ]]; then
            target=$(readlink -m "$path")
            if [[ -e "$target" && "$target" == "$NIX_BUILD_TOP"* && "$target" != "$sdkDir"* ]]; then
              cp -r -L "$path" "$dst"
            elif [[ -e "$target" ]]; then
              cp -d "$path" "$dst"
            fi
          elif [[ -f $path ]]; then
            cp "$path" "$dst"
          elif [[ -d $path ]]; then
            mkdir -p "$dst"
          fi
        done < <(find $sdkDir)

        mkdir -p $sdk/bin
        cp src/external/cctools-port/cctools/ld64/src/*-ld $sdk/bin
        cp src/external/cctools-port/cctools/ar/*-{ar,ranlib} $sdk/bin
      '';

      postFixup = ''
        storeRefs=$(grep -rl --exclude=mldr --exclude=darpath "$NIX_STORE" $out/libexec/darling \
          | grep -vxF \
            -e "$out/libexec/darling/bin/darling-binfmt" \
            -e "$out/libexec/darling/Library/Developer/DarlingCLT/usr/bin/ld" || true)

        if [[ -n $storeRefs ]]; then
          echo "$storeRefs"
          echo "Found references to $NIX_STORE in Darling root (see above)"
          exit 1
        fi

        patchelf --add-rpath "${lib.makeLibraryPath wrappedLibs}:${pkgs.addDriverRunpath.driverLink}/lib" \
          "$out/libexec/darling/usr/libexec/darling/mldr"
      '';

      meta = {
        description = "Open-source Darwin/macOS compatibility layer for Linux";
        homepage = "https://www.darlinghq.org";
        changelog = "https://github.com/darlinghq/darling/commits/${rev}";
        license = lib.licenses.gpl3Plus;
        sourceProvenance = with lib.sourceTypes; [fromSource];
        mainProgram = "darling";
        platforms = ["x86_64-linux"];
      };
    };
  };
}
