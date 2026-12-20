// The same small interface to Onigmo (with ONIGMO defined) and Oniguruma. Each is
// built as a library of its own, since the two export the same symbols.

#ifdef ONIGMO
#include <oniguruma.h>
#else
#include <Oniguruma/oniguruma.h>
#endif
#include <string.h>

#define PUBLIC __attribute__((visibility("default")))

enum { kNotBeginString = 1, kNotEndString = 2, kNotBeginPosition = 4 };

static OnigSyntaxType* syntax (int asciiTypes)
{
#ifdef ONIGMO
	// TextMate 2 cleared this flag at startup, so that \w, \d, and \s include non-ASCII characters
	static OnigSyntaxType unicode;
	onig_copy_syntax(&unicode, ONIG_SYNTAX_RUBY);
	onig_set_syntax_options(&unicode, unicode.options & ~ONIG_OPTION_ASCII_RANGE);
	return asciiTypes ? ONIG_SYNTAX_RUBY : &unicode;
#else
	return ONIG_SYNTAX_ONIGURUMA;
#endif
}

// Returns NULL and sets error (ONIG_MAX_ERROR_MESSAGE_LEN bytes) for an invalid pattern
PUBLIC void* engine_new (char const* pattern, size_t length, int asciiTypes, char* error)
{
#ifndef ONIGMO
	OnigEncoding encoding = ONIG_ENCODING_UTF8;
	onig_initialize(&encoding, 1);
#endif

	regex_t* res = NULL;
	OnigErrorInfo info;
	int r = onig_new(&res, (OnigUChar const*)pattern, (OnigUChar const*)pattern + length, ONIG_OPTION_CAPTURE_GROUP, ONIG_ENCODING_UTF8, syntax(asciiTypes), &info);
	if(r == ONIG_NORMAL)
		return res;

	onig_error_code_to_str((OnigUChar*)error, r, &info);
	return NULL;
}

// Returns the number of captures, whose first and last offsets are stored in captures, or the (negative) error code
PUBLIC int engine_search (void* regexp, char const* first, char const* last, char const* from, int flags, int* captures, int maxCaptures)
{
	static __thread OnigRegion* region;
	if(!region)
		region = onig_region_new();

	OnigUChar const* f = (OnigUChar const*)first;
	OnigUChar const* l = (OnigUChar const*)last;
	OnigUChar const* s = (OnigUChar const*)from;
#ifdef ONIGMO
	OnigOptionType options = (flags & kNotBeginString ? ONIG_OPTION_NOTBOS : 0) | (flags & kNotEndString ? ONIG_OPTION_NOTEOS : 0);
	long r = onig_search_gpos(regexp, f, l, flags & kNotBeginPosition ? NULL : s, s, l, region, options);
#else
	OnigOptionType options = (flags & kNotBeginString ? ONIG_OPTION_NOT_BEGIN_STRING : 0) | (flags & kNotEndString ? ONIG_OPTION_NOT_END_STRING : 0) | (flags & kNotBeginPosition ? ONIG_OPTION_NOT_BEGIN_POSITION : 0);
	long r = onig_search(regexp, f, l, s, l, region, options);
#endif
	if(r < 0)
		return (int)r;

	int count = region->num_regs < maxCaptures ? region->num_regs : maxCaptures;
	for(int i = 0; i < count; ++i)
	{
		captures[2*i]   = region->beg[i];
		captures[2*i+1] = region->end[i];
	}
	return count;
}
