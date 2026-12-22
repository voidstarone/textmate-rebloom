# Ruby 4.1 for arm64, for bundles that were moved from 1.8.7, see vendor/bundles/ruby4.
set(TEXTMATE_RUBY41_DIR "${CMAKE_CURRENT_BINARY_DIR}/output" CACHE INTERNAL "")
set(TEXTMATE_RUBY41_STAMP "${CMAKE_CURRENT_BINARY_DIR}/ruby41.stamp" CACHE INTERNAL "")

add_custom_command(
  OUTPUT "${TEXTMATE_RUBY41_STAMP}"
  COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/build.sh"
    "${CMAKE_CURRENT_BINARY_DIR}/work" "${TEXTMATE_RUBY41_DIR}" "${CMAKE_OSX_DEPLOYMENT_TARGET}"
  COMMAND ${CMAKE_COMMAND} -E touch "${TEXTMATE_RUBY41_STAMP}"
  DEPENDS build.sh
  COMMENT "Building Ruby 4.1 (takes a few minutes, only done once)"
  VERBATIM)
add_custom_target(ruby41 ALL DEPENDS "${TEXTMATE_RUBY41_STAMP}")

if(BUILD_TESTING)
  add_test(NAME ruby41 COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/tests/run.sh" "${TEXTMATE_RUBY41_DIR}")
endif()
