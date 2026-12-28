# SPDX-License-Identifier: GPL-3.0-or-later
#
# Tesseract4Android includes this module on 32-bit ARM. Only the CMake of the
# Android SDK has it; this stand-in builds the same NDK source with any CMake.
function(android_ndk_import_module_cpufeatures)
  set(dir "${CMAKE_ANDROID_NDK}/sources/android/cpufeatures")
  add_library(cpufeatures STATIC "${dir}/cpu-features.c")
  target_include_directories(cpufeatures PUBLIC "${dir}")
  target_link_libraries(cpufeatures PUBLIC dl)
endfunction()
