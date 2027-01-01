cmake_minimum_required(VERSION 3.16)
project(arcadia_host LANGUAGES CXX)

set(RUST_ARCHIVE "${CMAKE_CURRENT_SOURCE_DIR}/rust/${OHOS_ARCH}/libarcadia_native.a")
if(NOT EXISTS "${RUST_ARCHIVE}")
    message(FATAL_ERROR "Run python native/harmony/build-rust.py before packaging the HAP")
endif()

add_library(arcadia_host SHARED host.cpp)
target_compile_features(arcadia_host PRIVATE cxx_std_17)
target_link_libraries(arcadia_host PRIVATE "${RUST_ARCHIVE}" libace_napi.z.so libace_ndk.z.so
    libnative_window.so libnative_vsync.so libhilog_ndk.z.so dl m)
target_link_options(arcadia_host PRIVATE -Wl,--exclude-libs,ALL -Wl,--no-undefined)
