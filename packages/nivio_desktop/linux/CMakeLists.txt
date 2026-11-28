# Project-level configuration.
cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "nivio")
# The unique GTK application identifier for this application. See:
# https://wiki.gnome.org/HowDoI/ChooseApplicationID
set(APPLICATION_ID "com.nirmal.nivio")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(SET CMP0063 NEW)

# Load bundled libraries from the lib/ directory relative to the binary.
set(CMAKE_INSTALL_RPATH "$ORIGIN/lib")

# Root filesystem for cross-building.
if(FLUTTER_TARGET_PLATFORM_SYSROOT)
  set(CMAKE_SYSROOT ${FLUTTER_TARGET_PLATFORM_SYSROOT})
  set(CMAKE_FIND_ROOT_PATH ${CMAKE_SYSROOT})
  set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
  set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
  set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
  set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
endif()

# Define build configuration options.
if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
  set(CMAKE_BUILD_TYPE "Debug" CACHE
    STRING "Flutter build mode" FORCE)
  set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
    "Debug" "Profile" "Release")
endif()

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_14)
  target_compile_options(${TARGET} PRIVATE -Wall -Werror)
  target_compile_options(${TARGET} PRIVATE "$<$<NOT:$<CONFIG:Debug>>:-O3>")
  target_compile_definitions(${TARGET} PRIVATE "$<$<NOT:$<CONFIG:Debug>>:NDEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# System-level dependencies.
find_package(PkgConfig REQUIRED)
pkg_check_modules(GTK REQUIRED IMPORTED_TARGET gtk+-3.0)

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)

# Only the install-generated bundle's copy of the executable will launch
# correctly, since the resources must in the right relative locations. To avoid
# people trying to run the unbundled copy, put it in a subdirectory instead of
# the default top-level location.
set_target_properties(${BINARY_NAME}
  PROPERTIES
  RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/intermediates_do_not_run"
)


# FFmpegKit (HLS download muxing): use the "https" Linux bundle instead of the
# plugin's default "full-gpl" one. full-gpl links codec libraries from the
# Ubuntu 22.04 it was built on (libvpx.so.7, libx265.so.199, libshine,
# libtheora, ...), which other distros don't have under those names, so
# libffmpegkit.so failed to load and downloads failed (the Linux counterpart of
# Windows falling back to a system ffmpeg). The https bundle needs only
# libgnutls.so.30, libgmp.so.10, zlib and libc, and has everything downloads
# use: hls demuxer, mp4/matroska muxers, aac/srt/mov_text encoders, https.
# Setting FFMPEGKIT_LOCAL_DIR in the environment still overrides this.
set(NIVIO_FFMPEGKIT_VARIANT "https")
set(NIVIO_FFMPEGKIT_VERSION "8.1.3")
set(NIVIO_FFMPEGKIT_SHA256
  "854dc8e02e1e2dd992cea9f3104194894d1b3c2650aec6fd22985e27c1b42e26")
if(NOT DEFINED ENV{FFMPEGKIT_LOCAL_DIR})
  set(NIVIO_FFMPEGKIT_DIR
    "${CMAKE_BINARY_DIR}/ffmpeg-kit-${NIVIO_FFMPEGKIT_VARIANT}-${NIVIO_FFMPEGKIT_VERSION}")
  if(NOT EXISTS "${NIVIO_FFMPEGKIT_DIR}/ffmpeg-kit/lib/libffmpegkit.so")
    set(tag "${NIVIO_FFMPEGKIT_VERSION}-${NIVIO_FFMPEGKIT_VARIANT}")
    set(tar "ffmpeg-kit-linux-x86_64-${NIVIO_FFMPEGKIT_VARIANT}-${NIVIO_FFMPEGKIT_VERSION}.tar.gz")
    set(tar_path "${CMAKE_BINARY_DIR}/${tar}")
    message(STATUS "FFmpegKit: downloading the ${NIVIO_FFMPEGKIT_VARIANT} bundle")
    # Retried: the GitHub asset host occasionally resets the TLS handshake.
    foreach(attempt RANGE 1 3)
      file(DOWNLOAD
        "https://github.com/sk3llo/ffmpeg_kit_flutter/releases/download/${tag}/${tar}"
        "${tar_path}"
        EXPECTED_HASH SHA256=${NIVIO_FFMPEGKIT_SHA256}
        STATUS status)
      list(GET status 0 status_code)
      if(status_code EQUAL 0)
        break()
      endif()
      message(STATUS "FFmpegKit download attempt ${attempt} failed: ${status}")
    endforeach()
    if(NOT status_code EQUAL 0)
      file(REMOVE "${tar_path}")
      message(FATAL_ERROR "FFmpegKit download failed: ${status}")
    endif()
    file(REMOVE_RECURSE "${NIVIO_FFMPEGKIT_DIR}")
    file(MAKE_DIRECTORY "${NIVIO_FFMPEGKIT_DIR}")
    execute_process(
      COMMAND ${CMAKE_COMMAND} -E tar xzf "${tar_path}"
      WORKING_DIRECTORY "${NIVIO_FFMPEGKIT_DIR}"
      RESULT_VARIABLE untar_result)
    file(REMOVE "${tar_path}")
    if(NOT untar_result EQUAL 0)
      message(FATAL_ERROR "Failed to extract ${tar}")
    endif()
  endif()
  # A cache entry, so the plugin's own set(... CACHE) doesn't replace it.
  set(FFMPEGKIT_LOCAL_DIR "${NIVIO_FFMPEGKIT_DIR}/ffmpeg-kit" CACHE PATH
    "FFmpegKit bundle used by ffmpeg_kit_flutter_new" FORCE)
endif()

# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)


# === Installation ===
# By default, "installing" just makes a relocatable bundle in the build
# directory.
set(BUILD_BUNDLE_DIR "${PROJECT_BINARY_DIR}/bundle")
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

# Start with a clean build bundle directory every time.
install(CODE "
  file(REMOVE_RECURSE \"${BUILD_BUNDLE_DIR}/\")
  " COMPONENT Runtime)

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}/lib")

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

foreach(bundled_library ${PLUGIN_BUNDLED_LIBRARIES})
  install(FILES "${bundled_library}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endforeach(bundled_library)

# Copy the native assets provided by the build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/linux/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime)

# Fully re-copy the assets directory on each build to avoid having stale files
# from a previous install.
set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Install the AOT library on non-Debug builds only.
if(NOT CMAKE_BUILD_TYPE MATCHES "Debug")
  install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# Install the .desktop file for URL scheme registration (nivio://).
install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/nivio.desktop"
  DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

# Install the app icon
install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/nivio.png"
  DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)
