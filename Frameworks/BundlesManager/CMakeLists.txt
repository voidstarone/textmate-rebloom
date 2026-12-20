add_library(BundlesManager STATIC)
file(GLOB _src src/*.cc src/*.mm)
target_sources(BundlesManager PRIVATE ${_src})
textmate_framework(BundlesManager)
target_link_libraries(BundlesManager PUBLIC
  OakAppKit OakFoundation OakSystem bundles io ns regexp text "-framework Foundation" "-framework Security"
  "-framework AppKit" "-framework CoreText" "-framework ImageIO")

textmate_add_tests(BundlesManager)
if(TARGET BundlesManager_tests)
  target_link_libraries(BundlesManager_tests PRIVATE parse theme) # to use what was converted
endif()
