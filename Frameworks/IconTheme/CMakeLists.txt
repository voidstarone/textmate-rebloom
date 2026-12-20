add_library(IconTheme STATIC)
file(GLOB _src src/*.mm)
target_sources(IconTheme PRIVATE ${_src})
textmate_framework(IconTheme)
target_include_directories(IconTheme PRIVATE
  $<TARGET_PROPERTY:scm,INTERFACE_INCLUDE_DIRECTORIES>)
target_link_libraries(IconTheme PUBLIC
  TMFileReference OakFoundation bundles io ns "-framework Cocoa" "-framework CoreText")

textmate_add_tests(IconTheme)
if(TARGET IconTheme_tests)
  target_link_libraries(IconTheme_tests PRIVATE scm)
endif()
