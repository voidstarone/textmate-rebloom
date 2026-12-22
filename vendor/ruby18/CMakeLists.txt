# Ruby 1.8.7 for arm64. Most commands in the default bundles need Ruby 1.8, and the
# one which they download is for Intel, i.e. needs Rosetta.
set(TEXTMATE_RUBY18_DIR "${CMAKE_CURRENT_BINARY_DIR}/output" CACHE INTERNAL "")
set(TEXTMATE_RUBY18_STAMP "${CMAKE_CURRENT_BINARY_DIR}/ruby18.stamp" CACHE INTERNAL "")

file(GLOB _ext ext/*.c)
add_custom_command(
  OUTPUT "${TEXTMATE_RUBY18_STAMP}"
  COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/build.sh"
    "${CMAKE_CURRENT_BINARY_DIR}/work" "${TEXTMATE_RUBY18_DIR}" "${CMAKE_OSX_DEPLOYMENT_TARGET}"
  COMMAND ${CMAKE_COMMAND} -E touch "${TEXTMATE_RUBY18_STAMP}"
  DEPENDS build.sh relocatable.patch ruby-1.8.7-p374.tar.bz2 ${_ext}
  COMMENT "Building Ruby 1.8.7 (takes a minute, only done once)"
  VERBATIM)
add_custom_target(ruby18 ALL DEPENDS "${TEXTMATE_RUBY18_STAMP}")

if(BUILD_TESTING)
  add_test(NAME ruby18 COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/tests/run.sh" "${TEXTMATE_RUBY18_DIR}")
endif()
