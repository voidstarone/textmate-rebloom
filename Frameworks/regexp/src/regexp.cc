#include "regexp.h"
#include "private.h"

#include <oak/oak.h>
#include <text/format.h>

namespace regexp
{
	std::string escape (std::string ptrn)
	{
		char const* const specialChars = "[]{}()|*.\\?+^$#";

		auto last = ptrn.size();
		while(last > 0)
		{
			last = ptrn.find_last_of(specialChars, last-1);
			if(last == std::string::npos)
				break;
			ptrn.insert(last, "\\");
		}
		return ptrn;
	}

	// With ONIG_OPTION_NOT_END_STRING, which the parser sets for lines ending with a newline,
	// Oniguruma never matches \Z. Onigmo, which we used before, only did so for \z.
	static std::string replace_semi_end_anchors (std::string const& pattern)
	{
		std::string res;
		size_t classDepth = 0;
		for(size_t i = 0; i < pattern.size(); ++i)
		{
			if(pattern[i] == '\\' && i+1 < pattern.size())
			{
				if(pattern[++i] == 'Z' && classDepth == 0)
						res += "(?!\\n?+\\O)"; // at most a newline is left
				else	res.append(pattern, i-1, 2);
				continue;
			}

			if(pattern[i] == '[')
				++classDepth;
			else if(pattern[i] == ']' && classDepth)
				--classDepth;
			res += pattern[i];
		}
		return res;
	}

	// =============
	// = pattern_t =
	// =============

	void pattern_t::init (std::string const& pattern, OnigOptionType options)
	{
		OnigRegex tmp = nullptr;

		std::string const source = replace_semi_end_anchors(pattern); // einfo points into it
		OnigErrorInfo einfo;
		int r = compile_pattern(&tmp, source, options, &einfo);
		if(r == ONIG_NORMAL)
		{
			compiled_pattern.reset(tmp, onig_free);
		}
		else
		{
			OnigUChar s[ONIG_MAX_ERROR_MESSAGE_LEN];
			onig_error_code_to_str(s, r, &einfo);
			os_log_error(OS_LOG_DEFAULT, "pattern_t: %{public}s (%{public}s)", s, pattern.c_str());

			if(tmp)
				onig_free(tmp);
		}
	}

	pattern_t::pattern_t (char const* pattern, OnigOptionType options) : pattern_string(pattern)
	{
		init(pattern, options);
	}

	pattern_t::pattern_t (std::string const& pattern, OnigOptionType options) : pattern_string(pattern)
	{
		init(pattern, options);
	}

	pattern_t::pattern_t (std::string const& pattern, std::string const& str_options) : pattern_string(pattern)
	{
		OnigOptionType options = ONIG_OPTION_NONE;
		for(auto const& it : str_options)
		{
			switch(it)
			{
				case 'e': options |= ONIG_OPTION_EXTEND;     break;
				// case 'g': options |= ONIG_OPTION_REPEAT;     break;
				case 'i': options |= ONIG_OPTION_IGNORECASE; break;
				case 'm': options |= ONIG_OPTION_MULTILINE;  break;
				case 's': options |= ONIG_OPTION_SINGLELINE; break;
			}
		}
		init(pattern, options);
	}

	// ===========
	// = match_t =
	// ===========

	std::map<std::string, std::string> const& match_t::captures () const
	{
		if(!captured_variables)
			captured_variables.reset(new std::map<std::string, std::string>(extract_captures((OnigUChar const*)buffer(), region.get(), compiled_pattern.get())));
		return *captured_variables;
	}

	std::multimap<std::string, std::pair<size_t, size_t> > const& match_t::capture_indices () const
	{
		struct helper_t
		{
			static int main (OnigUChar const* name, OnigUChar const* name_end, int len, int* list, OnigRegex pattern, void* udata)
			{
				match_t const& m = *((match_t const*)udata);
				for(int* it = list; it != list + len; ++it)
				{
					if(m.did_match(*it))
						m.captured_indices->insert(std::make_pair(std::string(name, name_end), std::make_pair(m.begin(*it), m.end(*it))));
				}
				return 0;
			}
		};

		if(!captured_indices)
		{
			captured_indices = std::make_shared<std::multimap<std::string, std::pair<size_t, size_t>>>();
			for(size_t i = 0; i < size(); ++i)
			{
				if(did_match(i))
					captured_indices->insert(std::make_pair(std::to_string(i), std::make_pair(begin(i), end(i))));
			}
			onig_foreach_name(compiled_pattern.get(), &helper_t::main, (void*)this);
		}
		return *captured_indices;
	}

	std::string match_t::operator[] (size_t i) const
	{
		return did_match(i) ? std::string(buffer() + begin(i), buffer() + end(i)) : NULL_STR;
	}

	// ============
	// = Matching =
	// ============

	// Find the last match which ends no later than ‘from’. Oniguruma lets it end a character
	// after where the search starts, so start a character earlier. That leaves out an empty
	// match at ‘from’ itself, so look for that first.
	static int search_backward (OnigRegex regexp, OnigUChar const* first, OnigUChar const* last, OnigUChar const* from, OnigUChar const* to, OnigRegion* region, OnigOptionType options)
	{
		if(from == last)
			return onig_search(regexp, first, last, from, to, region, options);

		int r = onig_search(regexp, first, last, from, from, region, options);
		if(r >= 0 ? first + region->end[0] <= from : r != ONIG_MISMATCH)
			return r;

		if(from <= to)
			return ONIG_MISMATCH;

		OnigUChar const* start = onigenc_get_prev_char_head(ONIG_ENCODING_UTF8, first, from);
		return onig_search(regexp, first, last, start, to, region, options | ONIG_OPTION_NOT_BEGIN_POSITION); // \G is at ‘from’
	}

	match_t search (pattern_t const& ptrn, char const* first, char const* last, char const* from, char const* to, OnigOptionType options)
	{
		if(ptrn)
		{
			struct helper_t { static void region_free (OnigRegion* r) { onig_region_free(r, 1); } };
			regexp::region_ptr region(onig_region_new(), &helper_t::region_free);
			from = from ?: first;
			to   = to ?: last;
			auto const searchFunction = from < to ? &onig_search : &search_backward;
			int r = searchFunction(ptrn.get().get(), (OnigUChar const*)first, (OnigUChar const*)last, (OnigUChar const*)from, (OnigUChar const*)to, region.get(), options);
			if(r >= 0)
				return match_t(region, ptrn.get(), first);

			if(r != ONIG_MISMATCH) // for example too much backtracking
			{
				OnigUChar s[ONIG_MAX_ERROR_MESSAGE_LEN];
				onig_error_code_to_str(s, r);
				os_log_error(OS_LOG_DEFAULT, "search: %{public}s (%{public}s)", s, to_s(ptrn).c_str());
			}
		}
		return match_t();
	}

	match_t search (pattern_t const& ptrn, std::string const& str)
	{
		return search(ptrn, str.data(), str.data() + str.size());
	}

	// =====================
	// = Syntax validation =
	// =====================

	std::string validate (std::string const& pattern)
	{
		std::string const source = replace_semi_end_anchors(pattern); // einfo points into it
		OnigErrorInfo einfo;
		OnigRegex tmp = nullptr;
		int r = compile_pattern(&tmp, source, ONIG_OPTION_NONE, &einfo);
		if(tmp)
			onig_free(tmp);

		std::string error = NULL_STR;
		if(r != ONIG_NORMAL)
		{
			OnigUChar s[ONIG_MAX_ERROR_MESSAGE_LEN];
			onig_error_code_to_str(s, r, &einfo);
			error = std::string(s, s + strlen((char const*)s));
		}
		return error;
	}
} /* regexp */
