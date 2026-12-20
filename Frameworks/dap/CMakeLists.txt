# Client of the Debug Adapter Protocol. Foundation only: no user interface.
add_library(dap STATIC)
file(GLOB _src CONFIGURE_DEPENDS src/*.mm)
target_sources(dap PRIVATE ${_src})
textmate_framework(dap)
target_link_libraries(dap PUBLIC "-framework Foundation")
textmate_add_tests(dap) # tests/t_*: framing and launch configurations

# Sessions call back on the main queue, which the generic runner does not serve.
if(BUILD_TESTING)
  add_executable(dap_session_tests tests/session_tests.mm)
  target_link_libraries(dap_session_tests PRIVATE dap ${TEXTMATE_DEBUG_LIBS})
  target_compile_definitions(dap_session_tests PRIVATE
    DAP_TEST_FIXTURE_DIR="${CMAKE_CURRENT_SOURCE_DIR}/tests/fixtures")
  add_test(NAME dap_session COMMAND dap_session_tests fake)

  # With the real adapter. Skipped when Xcode’s lldb-dap is not installed.
  add_test(NAME dap_lldb COMMAND dap_session_tests lldb)
  set_tests_properties(dap_lldb PROPERTIES SKIP_RETURN_CODE 77 TIMEOUT 180)
endif()
