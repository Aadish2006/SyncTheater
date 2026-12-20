cmake_minimum_required(VERSION 3.22.1)
project("synctheater_native")

add_library(
  synctheater_native
  SHARED
  sync_client.cpp
)

target_include_directories(
  synctheater_native
  PRIVATE
  ${CMAKE_CURRENT_SOURCE_DIR}/../../../../../protocol
)

find_library(log-lib log)
find_library(aaudio-lib aaudio)

target_link_libraries(
  synctheater_native
  ${log-lib}
  ${aaudio-lib}
)
