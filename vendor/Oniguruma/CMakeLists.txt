add_library(Oniguruma STATIC)

# Only UTF-8 is used, so leave out the other encodings, and the POSIX and GNU interfaces.
set(_names
  regcomp regenc regerror regexec regext regparse regsyntax regtrav regversion st
  ascii unicode utf8
  unicode_fold1_key unicode_fold2_key unicode_fold3_key unicode_unfold_key)
list(TRANSFORM _names PREPEND "vendor/src/")
list(TRANSFORM _names APPEND ".c")
target_sources(Oniguruma PRIVATE ${_names})

# Create symlink so <Oniguruma/oniguruma.h> resolves
file(MAKE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/include")
if(NOT EXISTS "${CMAKE_CURRENT_BINARY_DIR}/include/Oniguruma")
  file(CREATE_LINK
    "${CMAKE_CURRENT_SOURCE_DIR}/vendor/src"
    "${CMAKE_CURRENT_BINARY_DIR}/include/Oniguruma"
    SYMBOLIC)
endif()
target_include_directories(Oniguruma PUBLIC
  "${CMAKE_CURRENT_BINARY_DIR}/include")
target_include_directories(Oniguruma PRIVATE
  "${CMAKE_CURRENT_SOURCE_DIR}"
  "${CMAKE_CURRENT_SOURCE_DIR}/vendor/src")

target_compile_definitions(Oniguruma PRIVATE HAVE_CONFIG_H)

textmate_add_tests(Oniguruma)

if(ONIGMO_SOURCE_DIR)
  add_subdirectory(compare)
endif()
