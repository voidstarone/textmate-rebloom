add_library(Oniguruma STATIC)

# Only UTF-8 is used, so leave out the other encodings, and the POSIX and GNU interfaces.
set(_names
  regcomp regenc regerror regext regparse regsyntax regtrav regversion st
  ascii unicode utf8
  unicode_fold1_key unicode_fold2_key unicode_fold3_key unicode_unfold_key)
list(TRANSFORM _names PREPEND "vendor/src/")
list(TRANSFORM _names APPEND ".c")
target_sources(Oniguruma PRIVATE ${_names})

# Patch a copy, as the submodule is the unmodified release
set(_regexec "${CMAKE_CURRENT_BINARY_DIR}/regexec.c")
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS dead-ends.patch vendor/src/regexec.c)
execute_process(
  COMMAND patch --silent --force -p2 -o "${_regexec}.new" vendor/src/regexec.c dead-ends.patch
  WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
  COMMAND_ERROR_IS_FATAL ANY)
file(COPY_FILE "${_regexec}.new" "${_regexec}" ONLY_IF_DIFFERENT)
target_sources(Oniguruma PRIVATE "${_regexec}")

# Most of the time for syntax highlighting is spent here, so prefer speed to size
target_compile_options(Oniguruma PRIVATE $<$<CONFIG:Release>:-O3>)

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
