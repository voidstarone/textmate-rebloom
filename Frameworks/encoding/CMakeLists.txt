add_library(encoding STATIC)
file(GLOB _src src/*.mm)
target_sources(encoding PRIVATE ${_src})
textmate_framework(encoding)

textmate_add_tests(encoding)
if(TARGET encoding_tests)
  target_link_libraries(encoding_tests PRIVATE io) # test/jail.h
endif()
