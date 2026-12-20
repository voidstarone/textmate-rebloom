# Only with -DONIGMO_SOURCE_DIR=…, see compare.cc

file(GLOB _onigmo "${ONIGMO_SOURCE_DIR}/reg*.c")
list(FILTER _onigmo EXCLUDE REGEX "/reg(gnu|posix|poserr)\\.c$")
add_library(regexp_compare_onigmo MODULE EXCLUDE_FROM_ALL engine.c ${_onigmo}
  "${ONIGMO_SOURCE_DIR}/st.c"
  "${ONIGMO_SOURCE_DIR}/enc/ascii.c"
  "${ONIGMO_SOURCE_DIR}/enc/unicode.c"
  "${ONIGMO_SOURCE_DIR}/enc/utf8.c")
target_include_directories(regexp_compare_onigmo PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/.." "${ONIGMO_SOURCE_DIR}")
target_compile_definitions(regexp_compare_onigmo PRIVATE ONIGMO HAVE_STDARG_PROTOTYPES HAVE_PROTOTYPES)
target_compile_options(regexp_compare_onigmo PRIVATE -fvisibility=hidden -w)

add_library(regexp_compare_oniguruma MODULE EXCLUDE_FROM_ALL engine.c)
target_link_libraries(regexp_compare_oniguruma PRIVATE Oniguruma)
target_compile_options(regexp_compare_oniguruma PRIVATE -fvisibility=hidden)

add_executable(regexp_compare EXCLUDE_FROM_ALL compare.cc)
target_link_libraries(regexp_compare PRIVATE plist ${TEXTMATE_DEBUG_LIBS})
target_compile_definitions(regexp_compare PRIVATE
  "ONIGMO_LIBRARY=\"$<TARGET_FILE:regexp_compare_onigmo>\""
  "ONIGURUMA_LIBRARY=\"$<TARGET_FILE:regexp_compare_oniguruma>\"")
add_dependencies(regexp_compare regexp_compare_onigmo regexp_compare_oniguruma)
