# arm64 replacements for Intel-only tools in the default bundles. TextMate puts them in
# place of those, see Frameworks/BundlesManager/src/BundleTools.h.
add_executable(check_open src/check_open.mm)
target_link_libraries(check_open PRIVATE "-framework AppKit" "-framework CoreServices")

add_executable(CocoaDialog src/CocoaDialog.mm)
target_link_libraries(CocoaDialog PRIVATE "-framework AppKit" "-framework UniformTypeIdentifiers")

if(BUILD_TESTING)
  add_test(NAME bundle-tools COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/tests/run.sh"
    $<TARGET_FILE:check_open> $<TARGET_FILE:CocoaDialog> $<TARGET_FILE:tidy> $<TARGET_FILE:pretty_plist>)
endif()
