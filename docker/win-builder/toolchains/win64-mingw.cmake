# CMake toolchain file: x86-64 Windows (MinGW ABI), llvm-mingw (UCRT).
#
# Fallback toolchain for lbp1:win-builder-mingw. Uses the llvm-mingw
# wrappers (clang + lld + libc++/libunwind, UCRT flavour) installed in
# /opt/llvm-mingw, and the dependency sysroot in /opt/winsdk.
#
# Usage:
#   cmake -S <src> -B <build> -G Ninja \
#     -DCMAKE_TOOLCHAIN_FILE=/opt/toolchains/win64-mingw.cmake \
#     -DCMAKE_BUILD_TYPE=Release

set(CMAKE_SYSTEM_NAME Windows)
set(CMAKE_SYSTEM_PROCESSOR x86_64)

set(_mingw_root /opt/llvm-mingw)
set(_mingw_triple x86_64-w64-mingw32)

set(CMAKE_C_COMPILER ${_mingw_root}/bin/${_mingw_triple}-clang)
set(CMAKE_CXX_COMPILER ${_mingw_root}/bin/${_mingw_triple}-clang++)
set(CMAKE_RC_COMPILER ${_mingw_root}/bin/${_mingw_triple}-windres)
set(CMAKE_AR ${_mingw_root}/bin/${_mingw_triple}-ar)
set(CMAKE_RANLIB ${_mingw_root}/bin/${_mingw_triple}-ranlib)

# llvm-mingw's headers default _WIN32_WINNT to 0x0601 (Windows 7). Target
# Windows 10 so Windows 8+ APIs used by ps3recomp (e.g.
# GetCurrentThreadStackLimits) are declared.
set(CMAKE_C_FLAGS_INIT "-D_WIN32_WINNT=0x0A00 -DWINVER=0x0A00")
set(CMAKE_CXX_FLAGS_INIT "-D_WIN32_WINNT=0x0A00 -DWINVER=0x0A00")

# Dependencies live in the cross sysroot, not on the Linux host.
set(CMAKE_FIND_ROOT_PATH /opt/winsdk)
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)

# Windows PE executables cannot be executed on the Linux build host.
unset(CMAKE_CROSSCOMPILING_EMULATOR)
unset(CMAKE_CROSSCOMPILING_EMULATOR CACHE)
