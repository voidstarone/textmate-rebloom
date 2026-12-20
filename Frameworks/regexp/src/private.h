#ifndef ONIGURUMA_PRIVATE_H_IXPGSI3B
#define ONIGURUMA_PRIVATE_H_IXPGSI3B

#include <Oniguruma/oniguruma.h>

// Like onig_new() for UTF-8 and our syntax. Safe to call from any thread.
int compile_pattern (OnigRegex* regexp, std::string const& pattern, OnigOptionType options, OnigErrorInfo* einfo);

std::map<std::string, std::string> extract_captures (OnigUChar const* buffer, OnigRegion const* match, OnigRegex regexp);

#endif /* end of include guard: ONIGURUMA_PRIVATE_H_IXPGSI3B */
