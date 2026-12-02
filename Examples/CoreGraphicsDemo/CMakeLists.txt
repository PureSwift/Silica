# coregraphics-demo: a C program drawing with CoreGraphics.
#
# Within Silica's build (SILICA_BUILD_COREGRAPHICS_DEMO), it links the
# libCoreGraphics built beside it. On its own, it links Apple's CoreGraphics
# framework on macOS, and elsewhere the libCoreGraphics Silica installs:
#
#   cmake -S Examples/CoreGraphicsDemo -B build/demo -G Ninja
#   cmake --build build/demo && build/demo/coregraphics-demo demo.ppm

cmake_minimum_required(VERSION 3.22...4.2)

if(NOT PROJECT_NAME)
  project(CoreGraphicsDemo LANGUAGES C)
endif()

add_executable(coregraphics-demo main.c)
set_target_properties(coregraphics-demo PROPERTIES C_STANDARD 11)

if(TARGET CoreGraphics)
  # Silica's own build: its libCoreGraphics, and its headers in the source tree.
  target_link_libraries(coregraphics-demo PRIVATE CoreGraphics)
  target_include_directories(coregraphics-demo PRIVATE
    ${PROJECT_SOURCE_DIR}/Sources/CSilicaCoreGraphics/include)
elseif(APPLE)
  find_library(COREGRAPHICS_FRAMEWORK CoreGraphics REQUIRED)
  target_link_libraries(coregraphics-demo PRIVATE ${COREGRAPHICS_FRAMEWORK})
else()
  # The installed libCoreGraphics, with <CoreGraphics/CoreGraphics.h> on the
  # include path.
  find_library(COREGRAPHICS_LIBRARY CoreGraphics REQUIRED)
  find_path(COREGRAPHICS_INCLUDE_DIR CoreGraphics/CoreGraphics.h REQUIRED)
  target_link_libraries(coregraphics-demo PRIVATE ${COREGRAPHICS_LIBRARY})
  target_include_directories(coregraphics-demo PRIVATE ${COREGRAPHICS_INCLUDE_DIR})
endif()

install(TARGETS coregraphics-demo RUNTIME DESTINATION bin)
