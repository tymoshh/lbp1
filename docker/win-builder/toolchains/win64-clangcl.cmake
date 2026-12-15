# CMake toolchain file: x86-64 Windows (MSVC ABI), clang-cl + lld-link.
#
# Uses the Microsoft CRT and Windows SDK splatted by xwin into /opt/xwin.
# clang-cl is Ubuntu's clang-20 (symlinked as /usr/local/bin/clang-cl),
# lld-link is lld-20. The sysroot for project dependencies (Vulkan headers,
# SDL2, glslang) is /opt/winsdk.
#
# Usage:
#   cmake -S <src> -B <build> -G Ninja \
#     -DCMAKE_TOOLCHAIN_FILE=/opt/toolchains/win64-clangcl.cmake \
#     -DCMAKE_BUILD_TYPE=Release

set(CMAKE_SYSTEM_NAME Windows)
set(CMAKE_SYSTEM_PROCESSOR x86_64)

# Compilers / binutils. clang-cl dispatches to C or C++ from the source
# extension, exactly as upstream ps3recomp's CI uses it.
set(CMAKE_C_COMPILER /usr/local/bin/clang-cl)
set(CMAKE_CXX_COMPILER /usr/local/bin/clang-cl)
set(CMAKE_LINKER /usr/local/bin/lld-link)
set(CMAKE_AR /usr/local/bin/llvm-lib)
set(CMAKE_RANLIB /usr/local/bin/llvm-ranlib)
set(CMAKE_MT /usr/local/bin/llvm-mt)
set(CMAKE_RC_COMPILER /usr/local/bin/llvm-rc)

set(_xwin_root /opt/xwin)
set(_xwin_flags "/vctoolsdir ${_xwin_root}/crt /winsdkdir ${_xwin_root}/sdk")

# clang-cl needs the MSVC headers on every compile. CMake invokes lld-link
# directly for the link step, on Linux, so it gets explicit /libpath: entries
# instead of clang-cl's /vctoolsdir and /winsdkdir flags.
set(CMAKE_C_FLAGS_INIT "${_xwin_flags} -Wno-unused-command-line-argument")
set(CMAKE_CXX_FLAGS_INIT "${_xwin_flags} -Wno-unused-command-line-argument")
set(CMAKE_ASM_FLAGS_INIT "${_xwin_flags}")
set(_xwin_libpaths
    "/libpath:${_xwin_root}/crt/lib/x86_64 /libpath:${_xwin_root}/sdk/lib/ucrt/x86_64 /libpath:${_xwin_root}/sdk/lib/um/x86_64")
set(CMAKE_EXE_LINKER_FLAGS_INIT "${_xwin_libpaths}")
set(CMAKE_SHARED_LINKER_FLAGS_INIT "${_xwin_libpaths}")
set(CMAKE_MODULE_LINKER_FLAGS_INIT "${_xwin_libpaths}")

# Dependencies live in the cross sysroot, not on the Linux host.
set(CMAKE_FIND_ROOT_PATH /opt/winsdk)
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)

# Windows PE executables cannot be executed on the Linux build host.
unset(CMAKE_CROSSCOMPILING_EMULATOR)
unset(CMAKE_CROSSCOMPILING_EMULATOR CACHE)
