cmake_minimum_required(VERSION 3.22.1)
project(mesting_kugou_bass LANGUAGES CXX)

add_library(mesting_kugou_bass SHARED
    kugou_bass_bridge.cpp kugou_isolate_bridge.cpp kugou_lity_bridge.cpp
    kugou_panorama_bridge.cpp kugou_ar_bridge.cpp kugou_rotate_bridge.cpp
    kugou_creative_bridge.cpp kugou_virtualizer_bridge.cpp kugou_plus_bridge.cpp)
target_compile_features(mesting_kugou_bass PRIVATE cxx_std_17)
target_compile_options(mesting_kugou_bass PRIVATE -Wall -Wextra -Werror)
target_link_options(mesting_kugou_bass PRIVATE -Wl,-z,max-page-size=16384)
target_link_libraries(mesting_kugou_bass PRIVATE dl)
