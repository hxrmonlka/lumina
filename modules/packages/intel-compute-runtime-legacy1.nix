{
  inputs,
  lib,
  ...
}: {
  perSystem = {pkgs, ...}: let
    inherit (lib) cmakeBool;

    intel-graphics-compiler = pkgs.stdenv.mkDerivation {
      pname = "intel-graphics-compiler-legacy1";
      version = "2.34.4";

      srcs = [
        (pkgs.fetchFromGitHub {
          name = "igc";
          owner = "intel";
          repo = "intel-graphics-compiler";
          rev = "v2.34.4";
          hash = "sha256-w20nrn3wo9Dvv3BILYBzuJTTLXqcWaRAF7SiPtryhwk=";
        })
        (pkgs.fetchFromGitHub {
          name = "llvm-project";
          owner = "llvm";
          repo = "llvm-project";
          rev = "llvmorg-16.0.6";
          hash = "sha256-fspqSReX+VD+Nl/Cfq+tDcdPtnQPV1IRopNDfd5VtUs=";
        })
        (pkgs.fetchFromGitHub {
          name = "vc-intrinsics";
          owner = "intel";
          repo = "vc-intrinsics";
          rev = "v0.25.0";
          hash = "sha256-ozc1w3V5RqWHwqNHuefZJMN8RAYxrJxH9bd1BEqxfiQ=";
        })
        (pkgs.fetchFromGitHub {
          name = "opencl-clang";
          owner = "intel";
          repo = "opencl-clang";
          rev = "v16.0.11";
          hash = "sha256-ema1jTNMHs3pUituVb1NPllc6cA8eYJHtDOjuEzIDWM=";
        })
        (pkgs.fetchFromGitHub {
          name = "llvm-spirv";
          owner = "KhronosGroup";
          repo = "SPIRV-LLVM-Translator";
          rev = "v16.0.24";
          hash = "sha256-aTcwfQt2WdOA44jfHdD7x7oxt8emSDexgZnI7MPVqvU=";
        })
      ];

      patches = [
        ../../patches/intel-compute-runtime-legacy1/bump-cmake.patch
        ../../patches/intel-compute-runtime-legacy1/gcc15-llvm-header-fixes.patch
        ../../patches/intel-compute-runtime-legacy1/gcc15-allow-llvm-free-nonheap-object-warning.patch
        (pkgs.fetchpatch2 {
          name = "fix-ocltospirv-use-after-free.patch";
          url = "https://github.com/KhronosGroup/SPIRV-LLVM-Translator/commit/aea1ac74ed4301df12adbffff535f72f37d0bb13.patch?full_index=1";
          hash = "sha256-g4OfY6TmAkOcl9WeflSyvTtbz6a+88jahWnyeRnhLcU=";
          stripLen = 1;
          extraPrefix = "llvm-project/llvm/projects/llvm-spirv/";
        })
      ];

      sourceRoot = ".";
      cmakeDir = "../igc";

      postUnpack = ''
        chmod -R +w .
        mv opencl-clang llvm-spirv llvm-project/llvm/projects/
      '';

      postPatch = ''
        substituteInPlace igc/IGC/AdaptorOCL/igc-opencl.pc.in \
          --replace-fail '/@CMAKE_INSTALL_INCLUDEDIR@' "/include" \
          --replace-fail '/@CMAKE_INSTALL_LIBDIR@' "/lib"

        chmod +x igc/IGC/Scripts/igc_create_linker_script.sh
        patchShebangs --build igc/IGC/Scripts/igc_create_linker_script.sh

        git -C llvm-project init
        git -C llvm-project -c user.name=nixbld -c user.email= commit --allow-empty -m stub
        substituteInPlace llvm-project/llvm/projects/opencl-clang/cmake/modules/CMakeFunctions.cmake \
          --replace-fail 'COMMAND ''${GIT_EXECUTABLE} am --3way --keep-non-patch --ignore-whitespace -C0 ' \
                         'COMMAND patch -p1 --ignore-whitespace -i '
      '';

      nativeBuildInputs = [
        pkgs.bison
        pkgs.cmake
        pkgs.flex
        pkgs.git
        pkgs.ninja
        (pkgs.python3.withPackages (ps: [
          ps.mako
          ps.pyyaml
        ]))
        pkgs.zlib
      ];

      buildInputs = [
        pkgs.spirv-headers
        pkgs.spirv-tools
      ];

      strictDeps = true;

      doCheck = false;

      cmakeFlags = [
        "-DIGC_OPTION__SPIRV_TOOLS_MODE=Prebuilds"
        "-DIGC_OPTION__USE_PREINSTALLED_SPIRV_HEADERS=ON"
        "-DSPIRV-Headers_INCLUDE_DIR=${pkgs.spirv-headers}/include"
        "-DLLVM_EXTERNAL_SPIRV_HEADERS_SOURCE_DIR=${pkgs.spirv-headers.src}"
        "-Wno-dev"
      ];

      meta = {
        description = "LLVM-based compiler for OpenCL targeting Intel legacy Gen graphics hardware";
        homepage = "https://github.com/intel/intel-graphics-compiler";
        changelog = "https://github.com/intel/intel-graphics-compiler/releases/tag/v2.34.4";
        license = lib.licenses.mit;
        platforms = ["x86_64-linux"];
      };
    };

    intel-compute-runtime-legacy1 = pkgs.stdenv.mkDerivation (finalAttrs: {
      pname = "intel-compute-runtime-legacy1";
      version = "24.35.30872.41";

      src = pkgs.fetchFromGitHub {
        owner = "intel";
        repo = "compute-runtime";
        rev = finalAttrs.version;
        hash = "sha256-CnMIOAPnVhKVQxAcOZAuV5M4HJ2qftzEm9YdCuvkFbI=";
      };

      nativeBuildInputs = [
        pkgs.cmake
        pkgs.pkg-config
      ];

      buildInputs = [
        pkgs.intel-gmmlib
        intel-graphics-compiler
        pkgs.libva
        pkgs.level-zero
      ];

      patches = [
        ../../patches/intel-compute-runtime-legacy1/add-cstdint-include-gcc15.patch
        (pkgs.fetchpatch {
          url = "https://github.com/intel/compute-runtime/commit/c1eb6c1a183c2f69e0d6e9ed5aa042fac2201217.patch";
          hash = "sha256-O8ZJaxIr4TF73T+fyEbNjEYFbgwLxIUWoYnorxh8ZTo=";
        })
      ];

      cmakeFlags = [
        "-DSKIP_UNIT_TESTS=1"
        "-DIGC_DIR=${intel-graphics-compiler}"
        "-DOCL_ICD_VENDORDIR=${placeholder "out"}/etc/OpenCL/vendors"
        "-DCMAKE_INSTALL_LIBDIR=lib"
        (cmakeBool "NEO_LEGACY_PLATFORMS_SUPPORT" true)
      ];

      outputs = [
        "out"
        "drivers"
      ];

      hardeningDisable = ["fortify3"];

      postInstall = ''
        mv $out/etc/OpenCL/vendors/intel.icd $out/etc/OpenCL/vendors/intel-neo.icd

        mkdir -p $drivers/lib
        mv -t $drivers/lib $out/lib/libze_intel*
      '';

      postFixup = ''
        patchelf --set-rpath ${
          lib.makeLibraryPath [
            pkgs.intel-gmmlib
            intel-graphics-compiler
            pkgs.libva
            pkgs.stdenv.cc.cc
          ]
        } \
          $out/lib/intel-opencl/libigdrcl.so
      '';

      meta = {
        description = "Intel Graphics Compute Runtime oneAPI Level Zero and OpenCL with support for Gen8, Gen9 and Gen11 GPUs";
        mainProgram = "ocloc";
        homepage = "https://github.com/intel/compute-runtime";
        changelog = "https://github.com/intel/compute-runtime/releases/tag/${finalAttrs.version}";
        license = lib.licenses.mit;
        platforms = ["x86_64-linux"];
      };
    });
  in {
    packages.intel-graphics-compiler-legacy1 = intel-graphics-compiler;
    packages.intel-compute-runtime-legacy1 = intel-compute-runtime-legacy1;
  };
}
