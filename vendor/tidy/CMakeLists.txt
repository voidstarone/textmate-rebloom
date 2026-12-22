# HTML Tidy, for the HTML bundle, whose own copy is for Intel. Same version as that one.
add_executable(tidy)
file(GLOB _src vendor/src/*.c vendor/console/tidy.c)
target_sources(tidy PRIVATE ${_src})
target_include_directories(tidy PRIVATE vendor/include vendor/src)
target_compile_definitions(tidy PRIVATE
  LIBTIDY_VERSION="5.6.0" RELEASE_DATE="2017/11/25"
  SUPPORT_LOCALIZATIONS=1 SUPPORT_CONSOLE_APP=1 SUPPORT_GETPWNAM=1)
target_compile_options(tidy PRIVATE -w)
