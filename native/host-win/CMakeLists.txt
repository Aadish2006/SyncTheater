cmake_minimum_required(VERSION 3.20)
project(SyncTheaterWin LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

option(SYNC_WIN_BUILD_TESTS "Build sync_win_core unit & loopback tests" ON)
set(SYNC_OPUS_SOURCE_DIR "" CACHE PATH "Optional local path to libopus source tree")

include(FetchContent)
set(OPUS_BUILD_SHARED_LIBRARY OFF CACHE BOOL "" FORCE)
set(OPUS_BUILD_TESTING OFF CACHE BOOL "" FORCE)
set(OPUS_BUILD_PROGRAMS OFF CACHE BOOL "" FORCE)
set(OPUS_INSTALL_PKG_CONFIG_MODULE OFF CACHE BOOL "" FORCE)
set(OPUS_INSTALL_CMAKE_CONFIG_MODULE OFF CACHE BOOL "" FORCE)

if(SYNC_OPUS_SOURCE_DIR AND EXISTS "${SYNC_OPUS_SOURCE_DIR}/CMakeLists.txt")
  FetchContent_Declare(
    opus
    SOURCE_DIR "${SYNC_OPUS_SOURCE_DIR}"
  )
else()
  FetchContent_Declare(
    opus
    GIT_REPOSITORY https://gitlab.xiph.org/xiph/opus.git
    GIT_TAG v1.5.2
    GIT_SHALLOW TRUE
  )
endif()
FetchContent_MakeAvailable(opus)

add_library(sync_win_core STATIC
  src/platform_socket.cpp
  src/packet_codec.cpp
  src/node_registry.cpp
  src/clock_sync.cpp
  src/audio_dsp.cpp
  src/opus_codec.cpp
  src/host_session.cpp
  src/speaker_session.cpp
)

target_include_directories(sync_win_core
  PUBLIC
    ${CMAKE_CURRENT_SOURCE_DIR}/include
    ${CMAKE_CURRENT_SOURCE_DIR}/../protocol
    ${opus_SOURCE_DIR}/include
)

target_link_libraries(sync_win_core
  PUBLIC
    opus
)

if(WIN32)
  target_compile_definitions(sync_win_core PUBLIC NOMINMAX WIN32_LEAN_AND_MEAN _CRT_SECURE_NO_WARNINGS)
  target_link_libraries(sync_win_core PUBLIC ws2_32 iphlpapi)
else()
  find_package(Threads REQUIRED)
  target_link_libraries(sync_win_core PUBLIC Threads::Threads)
endif()

if(MSVC)
  target_compile_options(sync_win_core PRIVATE /W4 /permissive-)
else()
  target_compile_options(sync_win_core PRIVATE -Wall -Wextra -Wpedantic)
endif()

if(SYNC_WIN_BUILD_TESTS)
  enable_testing()
  add_executable(sync_win_core_tests
    tests/sync_win_core_tests.cpp
  )
  target_link_libraries(sync_win_core_tests PRIVATE sync_win_core)
  if(MSVC)
    target_compile_options(sync_win_core_tests PRIVATE /W4 /permissive-)
  else()
    target_compile_options(sync_win_core_tests PRIVATE -Wall -Wextra -Wpedantic)
  endif()
  add_test(NAME sync_win_core_tests COMMAND sync_win_core_tests)
endif()

if(WIN32)
  add_executable(SyncTheaterWinHost
    src/wasapi_audio.cpp
    src/main_win.cpp
  )
  target_link_libraries(SyncTheaterWinHost
    PRIVATE
      sync_win_core
      ole32
      avrt
      mmdevapi
      ksuser
  )
  if(MSVC)
    target_compile_options(SyncTheaterWinHost PRIVATE /W4 /permissive-)
  else()
    target_compile_options(SyncTheaterWinHost PRIVATE -Wall -Wextra -Wpedantic)
  endif()
endif()
