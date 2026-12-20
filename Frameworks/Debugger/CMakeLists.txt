# The debugger’s user interface, on top of the dap framework.
add_library(Debugger STATIC)
file(GLOB _src CONFIGURE_DEPENDS src/*.mm)
target_sources(Debugger PRIVATE ${_src})
textmate_framework(Debugger)
target_link_libraries(Debugger PUBLIC
  dap document ns text OakAppKit OakFoundation Preferences "-framework Cocoa")

# A program of its own for the main queue, as with dap_session_tests.
if(BUILD_TESTING)
  add_executable(debugger_tests tests/debugger_tests.mm)
  target_link_libraries(debugger_tests PRIVATE Debugger OakTextView ${TEXTMATE_DEBUG_LIBS})
  target_compile_definitions(debugger_tests PRIVATE
    DAP_TEST_FIXTURE_DIR="${CMAKE_SOURCE_DIR}/Frameworks/dap/tests/fixtures")
  add_test(NAME Debugger COMMAND debugger_tests)
endif()
