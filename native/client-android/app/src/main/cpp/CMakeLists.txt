cmake_minimum_required(VERSION 3.22.1)
project("synctheater_native")

include(FetchContent)
set(OPUS_BUILD_SHARED_LIBRARY OFF CACHE BOOL "" FORCE)
set(OPUS_BUILD_TESTING OFF CACHE BOOL "" FORCE)
set(OPUS_BUILD_PROGRAMS OFF CACHE BOOL "" FORCE)
set(OPUS_INSTALL_PKG_CONFIG_MODULE OFF CACHE BOOL "" FORCE)
set(OPUS_INSTALL_CMAKE_CONFIG_MODULE OFF CACHE BOOL "" FORCE)

FetchContent_Declare(
  opus
  GIT_REPOSITORY https://gitlab.xiph.org/xiph/opus.git
  GIT_TAG v1.5.2
  GIT_SHALLOW TRUE
)
FetchContent_MakeAvailable(opus)

add_library(
  synctheater_native
  SHARED
  sync_client.cpp
)

target_include_directories(
  synctheater_native
  PRIVATE
  ${CMAKE_CURRENT_SOURCE_DIR}/../../../../../protocol
  ${opus_SOURCE_DIR}/include
)

find_library(log-lib log)
find_library(aaudio-lib aaudio)

target_link_options(
  synctheater_native
  PRIVATE
  "-Wl,-z,max-page-size=16384"
)

target_link_libraries(
  synctheater_native
  opus
  ${log-lib}
  ${aaudio-lib}
)
