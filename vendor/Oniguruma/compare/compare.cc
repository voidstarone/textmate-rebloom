// Compares how Onigmo and Oniguruma compile and match the patterns of bundles.
//
//	cmake -B build-compare -G Ninja -DCMAKE_BUILD_TYPE=Release -DONIGMO_SOURCE_DIR=«github.com/textmate/Onigmo»
//	ninja -C build-compare regexp_compare
//	regexp_compare [--ascii] «text file» «details file» «folder of bundles» ...
//
// Each line of the text file is searched for all matches of each pattern. By default Onigmo
// is set up as in TextMate 2. With --ascii it uses plain Ruby syntax, where \w, \d, and \s
// only match ASCII characters.

#include <plist/plist.h>
#include <atomic>
#include <filesystem>
#include <fstream>
#include <set>
#include <thread>
#include <dlfcn.h>

static int const kMaxCaptures = 100;

struct engine_t
{
	engine_t (char const* path)
	{
		void* library = dlopen(path, RTLD_LOCAL|RTLD_NOW);
		if(!library)
		{
			fprintf(stderr, "%s\n", dlerror());
			exit(EX_UNAVAILABLE);
		}
		compile = (decltype(compile))dlsym(library, "engine_new");
		search  = (decltype(search))dlsym(library, "engine_search");
	}

	void* (*compile)(char const*, size_t, int, char*);
	int (*search)(void*, char const*, char const*, char const*, int, int*, int);
};

// Pattern → where it is used
typedef std::map<std::string, std::string> patterns_t;

struct pattern_t
{
	std::string source, location;
	void* onigmo;
	void* oniguruma;
	size_t matches = 0, differences = 0, asciiDifferences = 0;
	std::string log;
};

// The regular expressions of «${variable/regexp/format/}» and (for symbol lists) «s/regexp/format/»
static void collect_transforms (std::string const& str, bool isSymbolTransformation, std::string const& location, patterns_t& patterns)
{
	for(size_t i = 0; i < str.size(); ++i)
	{
		size_t first = std::string::npos;
		if(str.compare(i, 2, "${") == 0)
		{
			size_t slash = str.find_first_not_of("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_", i+2);
			if(slash != std::string::npos && slash > i+2 && str[slash] == '/')
				first = slash + 1;
		}
		else if(isSymbolTransformation && str.compare(i, 2, "s/") == 0 && (i == 0 || strchr("\n; ", str[i-1])))
		{
			first = i + 2;
		}

		if(first >= str.size() || str[first] == '/')
			continue;

		std::string regexp;
		for(size_t j = first; j < str.size(); ++j)
		{
			if(str[j] == '/')
			{
				patterns.emplace(regexp, location);
				i = j;
				break;
			}

			if(str[j] == '\\' && j+1 < str.size() && str[++j] != '/')
				regexp += '\\';
			regexp += str[j];
		}
	}
}

static void collect_patterns (plist::any_t const& value, std::string const& key, std::string const& location, patterns_t& patterns)
{
	static std::set<std::string> const kGrammarKeys = { "match", "begin", "end", "while", "firstLineMatch", "foldingStartMarker", "foldingStopMarker" };

	if(auto dictionary = plist::get<plist::dictionary_t>(&value))
	{
		for(auto const& pair : *dictionary)
			collect_patterns(pair.second, pair.first, location, patterns);
	}
	else if(auto array = plist::get<plist::array_t>(&value))
	{
		for(auto const& item : *array)
			collect_patterns(item, "", location, patterns);
	}
	else if(auto str = plist::get<std::string>(&value))
	{
		bool isPattern = location.find("/Syntaxes/") != std::string::npos ? kGrammarKeys.contains(key) : key.ends_with("Pattern") || key.starts_with("folding");
		if(isPattern)
			patterns.emplace(*str, location);
		else if(key == "symbolTransformation" || key == "content")
			collect_transforms(*str, key == "symbolTransformation", location, patterns);
	}
}

static std::string describe (int count, int const* captures)
{
	std::string res;
	for(int i = 0; i < count; ++i)
		res += "(" + std::to_string(captures[2*i]) + "," + std::to_string(captures[2*i+1]) + ")";
	return count < 0 ? "error " + std::to_string(count) : res;
}

static void compare_matches (engine_t const& onigmo, engine_t const& oniguruma, std::vector<std::string> const& lines, pattern_t& pattern)
{
	int lhs[2*kMaxCaptures], rhs[2*kMaxCaptures];
	for(size_t i = 0; i < lines.size(); ++i)
	{
		char const* first = lines[i].data();
		char const* last  = first + lines[i].size();
		int const flags   = (i & 1 ? 1 : 0) | 2 | (i & 2 ? 4 : 0); // as the parser does for a line ending with a newline

		for(char const* from = first; from < last; )
		{
			int lhsCount = onigmo.search(pattern.onigmo, first, last, from, flags, lhs, kMaxCaptures);
			int rhsCount = oniguruma.search(pattern.oniguruma, first, last, from, flags, rhs, kMaxCaptures);
			if(lhsCount != rhsCount || (lhsCount > 0 && memcmp(lhs, rhs, 2 * lhsCount * sizeof(int)) != 0))
			{
				++pattern.differences;
				if(std::all_of(first, last, [](unsigned char ch){ return ch < 0x80; }))
					++pattern.asciiDifferences;
				if(pattern.differences <= 3)
					pattern.log += "\tfrom " + std::to_string(from - first) + " with flags " + std::to_string(flags) + ": Onigmo " + describe(lhsCount, lhs) + ", Oniguruma " + describe(rhsCount, rhs) + ": " + lines[i];
				break;
			}

			if(lhsCount < 0)
				break;

			++pattern.matches;
			from = std::max(first + lhs[1], from + 1);
			while(from < last && (*from & 0xC0) == 0x80)
				++from;
		}
	}
}

int main (int argc, char const* argv[])
{
	bool asciiTypes = argc > 1 && strcmp(argv[1], "--ascii") == 0;
	if(asciiTypes)
		--argc, ++argv;

	if(argc < 4)
	{
		fprintf(stderr, "usage: regexp_compare [--ascii] text_file details_file bundles_folder ...\n");
		return EX_USAGE;
	}

	patterns_t patterns;
	for(int i = 3; i < argc; ++i)
	{
		for(auto const& entry : std::filesystem::recursive_directory_iterator(argv[i]))
		{
			static std::set<std::string> const kExtensions = { ".tmLanguage", ".tmPreferences", ".tmSnippet", ".plist" };
			if(entry.is_regular_file() && kExtensions.contains(entry.path().extension()))
				collect_patterns(plist::load(entry.path()), "", entry.path(), patterns);
		}
	}

	std::vector<std::string> lines;
	std::ifstream text(argv[1], std::ios::binary);
	for(std::string line; std::getline(text, line); )
		lines.push_back(line + "\n");

	engine_t const onigmo(ONIGMO_LIBRARY), oniguruma(ONIGURUMA_LIBRARY);
	std::ofstream details(argv[2]);

	std::vector<pattern_t> common;
	size_t onlyOnigmo = 0, onlyOniguruma = 0, neither = 0;
	for(auto const& pair : patterns)
	{
		char lhsError[256] = { }, rhsError[256] = { };
		pattern_t pattern = { pair.first, pair.second };
		pattern.onigmo    = onigmo.compile(pair.first.data(), pair.first.size(), asciiTypes, lhsError);
		pattern.oniguruma = oniguruma.compile(pair.first.data(), pair.first.size(), asciiTypes, rhsError);
		if(pattern.onigmo && pattern.oniguruma)
		{
			common.push_back(pattern);
			continue;
		}

		++(pattern.onigmo ? onlyOnigmo : (pattern.oniguruma ? onlyOniguruma : neither));
		details << "INVALID Onigmo: " << lhsError << "; Oniguruma: " << rhsError << "; " << pair.second << "\n" << pair.first << "\n";
	}
	printf("%zu patterns: %zu valid in both, %zu only in Onigmo, %zu only in Oniguruma, %zu in neither\n", patterns.size(), common.size(), onlyOnigmo, onlyOniguruma, neither);

	std::atomic<size_t> next = 0;
	std::vector<std::thread> threads;
	for(size_t i = 0; i < 4; ++i)
	{
		threads.emplace_back([&]{
			for(size_t j; (j = next++) < common.size(); )
				compare_matches(onigmo, oniguruma, lines, common[j]);
		});
	}

	for(auto& thread : threads)
		thread.join();

	size_t matches = 0, matching = 0, differing = 0, asciiDiffering = 0;
	for(auto const& pattern : common)
	{
		matches        += pattern.matches;
		matching       += pattern.matches ? 1 : 0;
		differing      += pattern.differences ? 1 : 0;
		asciiDiffering += pattern.asciiDifferences ? 1 : 0;
		if(pattern.differences)
			details << "DIFFERENT on " << pattern.differences << " lines (" << pattern.asciiDifferences << " ASCII); " << pattern.location << "\n" << pattern.source << "\n" << pattern.log;
	}
	printf("%zu lines: %zu identical matches of %zu patterns, %zu patterns differ (%zu on ASCII lines)\n", lines.size(), matches, matching, differing, asciiDiffering);
	return EX_OK;
}
