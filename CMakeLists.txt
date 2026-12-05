cmake_minimum_required(VERSION 3.20.1)
project(scifi-peripheral-example VERSION 0.1.0)

option(BUILD_FOR_ARM64 "Build for ARM64 architecture" OFF)

# Select the gateware profile whose clock and packet limit this driver uses.
set(AXON_TARGET_PROFILE "" CACHE STRING "Target profile (via | via-devkit | nerv512u-devkit)")
set(AXON_KNOWN_PROFILES nerv512u-devkit via via-devkit)

if(NOT AXON_TARGET_PROFILE)
  message(FATAL_ERROR
    "AXON_TARGET_PROFILE is not set. Configure with "
    "-DAXON_TARGET_PROFILE=<${AXON_KNOWN_PROFILES}>, or build via "
    "`synapsectl peripherals build driver --profile <profile> .`")
endif()
if(NOT AXON_TARGET_PROFILE IN_LIST AXON_KNOWN_PROFILES)
  message(FATAL_ERROR
    "Unknown AXON_TARGET_PROFILE '${AXON_TARGET_PROFILE}'. "
    "Known profiles: ${AXON_KNOWN_PROFILES}")
endif()
if(NOT IS_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/src/gateware/${AXON_TARGET_PROFILE}")
  message(FATAL_ERROR
    "AXON_TARGET_PROFILE '${AXON_TARGET_PROFILE}' has no gateware project at "
    "src/gateware/${AXON_TARGET_PROFILE}/.")
endif()

# via-devkit -> AXON_PROFILE_VIA_DEVKIT, consumed by
# src/driver/axon_test_source_constants.h to pick CLK_FREQ_HZ.
string(TOUPPER "${AXON_TARGET_PROFILE}" AXON_PROFILE_DEFINE)
string(REPLACE "-" "_" AXON_PROFILE_DEFINE "${AXON_PROFILE_DEFINE}")
set(AXON_PROFILE_DEFINE "AXON_PROFILE_${AXON_PROFILE_DEFINE}")
message(STATUS "Target profile: ${AXON_TARGET_PROFILE} (${AXON_PROFILE_DEFINE})")
option(USE_LOCAL_SDK "Use locally built scifi-peripheral-sdk instead of system install" OFF)
set(LOCAL_SDK_PATH "scifi-peripheral-sdk" CACHE PATH "Path to local SDK build directory")

if(BUILD_FOR_ARM64 AND NOT CMAKE_HOST_SYSTEM_PROCESSOR MATCHES "aarch64|arm64")
  message(STATUS "Cross compiling for ARM64")
  set(CMAKE_SYSTEM_NAME Linux)
  set(CMAKE_SYSTEM_PROCESSOR aarch64)
  set(CMAKE_C_COMPILER /usr/bin/aarch64-linux-gnu-gcc)
  set(CMAKE_CXX_COMPILER /usr/bin/aarch64-linux-gnu-g++)
  set(CMAKE_FIND_ROOT_PATH /usr/aarch64-linux-gnu)
endif()

find_package(cppzmq REQUIRED)
find_package(Protobuf REQUIRED CONFIG)
find_package(spdlog REQUIRED CONFIG)

if(USE_LOCAL_SDK)
  message(STATUS "Using local SDK from: ${LOCAL_SDK_PATH}")
  set(SDK_LIB_PATH "${LOCAL_SDK_PATH}")
  set(SDK_LIB_NAME "scifi-peripheral-sdk")
  link_directories(${SDK_LIB_PATH})
  include_directories("${LOCAL_SDK_PATH}/include")
  set(SCIFI_PERIPHERAL_SDK_LIB ${SDK_LIB_NAME})
else()
  find_library(SCIFI_PERIPHERAL_SDK_LIB
    NAMES scifi-peripheral-sdk libscifi-peripheral-sdk.so.0
    REQUIRED
  )
endif()

message(STATUS "SCIFI_PERIPHERAL_SDK_LIB: ${SCIFI_PERIPHERAL_SDK_LIB}")

# Sources for the plugin .so.
#
# Note: the *only* file unique to "this plugin is loadable" is
# axon_test_source_plugin.cpp — it contains the SCIFI_REGISTER_PERIPHERAL(...)
# block. The peripheral .cpp holds the dummy-source implementation.
set(PLUGIN_SOURCES
  src/driver/axon_test_source_peripheral.cpp
  src/driver/axon_test_source_plugin.cpp
)

add_library(scifi-axon-test-source SHARED ${PLUGIN_SOURCES})

set_target_properties(scifi-axon-test-source PROPERTIES
  CXX_STANDARD 20
  CXX_STANDARD_REQUIRED ON
  CXX_EXTENSIONS OFF
  POSITION_INDEPENDENT_CODE ON
  # Plugin entry point is the only exported symbol; everything else stays hidden
  # to keep the plugin ABI surface minimal and avoid clashing with host symbols.
  CXX_VISIBILITY_PRESET hidden
  VISIBILITY_INLINES_HIDDEN ON
  # Bare filename: synapsectl deploy places this directly into /usr/lib/scifi/plugins/.
  PREFIX ""
  OUTPUT_NAME "axon_test_source"
)

target_include_directories(scifi-axon-test-source PRIVATE
  ${CMAKE_CURRENT_SOURCE_DIR}/src/driver
)

target_compile_options(scifi-axon-test-source PRIVATE -Wall -Wno-psabi)

target_compile_definitions(scifi-axon-test-source PRIVATE ${AXON_PROFILE_DEFINE})

# Gateware is built first. Exactly one image and its sibling summary define
# the requested payload limit; rounded FIFO allocation is not that limit.
file(GLOB AXON_IMAGES "${CMAKE_CURRENT_SOURCE_DIR}/src/gateware/${AXON_TARGET_PROFILE}/build/bitstreams/*.bit")
file(GLOB AXON_SUMMARIES "${CMAKE_CURRENT_SOURCE_DIR}/src/gateware/${AXON_TARGET_PROFILE}/build/bitstreams/*.summary.json")
list(LENGTH AXON_IMAGES AXON_IMAGE_COUNT)
list(LENGTH AXON_SUMMARIES AXON_SUMMARY_COUNT)
if(NOT AXON_IMAGE_COUNT EQUAL 1 OR NOT AXON_SUMMARY_COUNT EQUAL 1)
  message(FATAL_ERROR "Build gateware first: exactly one image and summary are required")
endif()
list(GET AXON_IMAGES 0 AXON_IMAGE)
list(GET AXON_SUMMARIES 0 AXON_SUMMARY)
string(REGEX REPLACE "\\.bit$" ".summary.json" AXON_EXPECTED_SUMMARY "${AXON_IMAGE}")
if(NOT AXON_SUMMARY STREQUAL AXON_EXPECTED_SUMMARY)
  message(FATAL_ERROR "Gateware summary is not the image sibling")
endif()
file(READ "${AXON_SUMMARY}" AXON_SUMMARY_JSON)
string(JSON AXON_SUMMARY_PROFILE GET "${AXON_SUMMARY_JSON}" target_profile)
if(NOT AXON_SUMMARY_PROFILE STREQUAL AXON_TARGET_PROFILE)
  message(FATAL_ERROR "Gateware summary profile does not match the driver")
endif()
string(JSON AXON_PERIPHERAL_COUNT LENGTH "${AXON_SUMMARY_JSON}" peripherals)
set(AXON_MATCH_COUNT 0)
if(AXON_PERIPHERAL_COUNT GREATER 0)
  math(EXPR AXON_LAST_PERIPHERAL "${AXON_PERIPHERAL_COUNT} - 1")
  foreach(AXON_INDEX RANGE 0 ${AXON_LAST_PERIPHERAL})
    string(JSON AXON_NAME GET "${AXON_SUMMARY_JSON}" peripherals ${AXON_INDEX} name)
    if(AXON_NAME STREQUAL "axon_test_source")
      math(EXPR AXON_MATCH_COUNT "${AXON_MATCH_COUNT} + 1")
      string(JSON AXON_REGISTRATION GET "${AXON_SUMMARY_JSON}" peripherals ${AXON_INDEX} dev_peripheral_id)
      string(JSON AXON_RECORD_TYPE GET "${AXON_SUMMARY_JSON}" peripherals ${AXON_INDEX} type)
      string(JSON AXON_MAX_PAYLOAD_WORDS GET "${AXON_SUMMARY_JSON}" peripherals ${AXON_INDEX} max_tx_payload_words)
      if(NOT AXON_REGISTRATION EQUAL 61441 OR NOT AXON_RECORD_TYPE STREQUAL "record")
        message(FATAL_ERROR "Gateware summary has the wrong axon_test_source registration")
      endif()
    endif()
  endforeach()
endif()
if(NOT AXON_MATCH_COUNT EQUAL 1 OR NOT AXON_MAX_PAYLOAD_WORDS MATCHES "^[1-9][0-9]*$")
  message(FATAL_ERROR "A unique positive axon_test_source payload limit is required")
endif()
target_compile_definitions(scifi-axon-test-source PRIVATE AXON_MAX_PAYLOAD_WORDS=${AXON_MAX_PAYLOAD_WORDS})


target_link_libraries(scifi-axon-test-source
  PUBLIC
    cppzmq
    protobuf::libprotobuf
    ${SCIFI_PERIPHERAL_SDK_LIB}
  PRIVATE
    spdlog::spdlog
)

# Resolve transitive NEEDED libs from the SDK's deps (placed in /opt/scifi/lib
# by scifi-headstage-shared-libraries in the builder image, mirroring the
# synapse-example-app convention).
target_link_options(scifi-axon-test-source PRIVATE -Wl,-rpath-link,/opt/scifi/lib)

# Note: this CMakeLists.txt only builds the .so. The .deb packaging happens in
# `synapsectl peripherals build`, which stages files (this .so + the SDK shared
# library extracted from the builder image's /usr/lib) into a temp dir and runs
# `fpm` with Section=synapse-peripherals. scifi-server's DeployApp gRPC handler
# gates installs by that Section, so it has to match exactly.
