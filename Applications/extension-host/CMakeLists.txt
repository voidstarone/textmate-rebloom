# Prototype that runs the code of VS Code extensions, see docs/vscode-extension-host.md.
# It is not a part of the application.
if(BUILD_TESTING)
  find_program(TEXTMATE_NODE_EXECUTABLE node)
  if(TEXTMATE_NODE_EXECUTABLE)
    add_test(NAME extension-host COMMAND ${TEXTMATE_NODE_EXECUTABLE} --test ${CMAKE_CURRENT_SOURCE_DIR}/tests/host.test.js)
    set_tests_properties(extension-host PROPERTIES TIMEOUT 60)
  endif()
endif()
