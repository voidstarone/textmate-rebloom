#include <regexp/regexp.h>
#include <atomic>
#include <thread>

static std::string first_match (std::string const& ptrn, std::string const& subject, OnigOptionType options = ONIG_OPTION_NONE)
{
	regexp::pattern_t const compiled = ptrn;
	OAK_MASSERT(ptrn, compiled);
	auto const match = regexp::search(compiled, subject.data(), subject.data() + subject.size(), nullptr, nullptr, options);
	return match ? std::to_string(match.begin()) + "-" + std::to_string(match.end()) : "none";
}

void test_variable_length_look_behind ()
{
	OAK_ASSERT_EQ(first_match("(?<=foo\\s*)bar",        "bar foo   bar"), "10-13");
	OAK_ASSERT_EQ(first_match("(?<=a(?:b|cd)e)x",       "abex"),          "3-4");
	OAK_ASSERT_EQ(first_match("(?<=a(?:b|cd)e)x",       "acdex"),         "4-5");
	OAK_ASSERT_EQ(first_match("(?<!\\bimport\\s+)name", "import  name"),  "none");
	OAK_ASSERT_EQ(first_match("(?<!\\bimport\\s+)name", "export  name"),  "8-12");
	OAK_ASSERT_EQ(regexp::validate("(?<=foo\\s*)bar"), NULL_STR);
}

void test_absent_operator ()
{
	OAK_ASSERT_EQ(first_match("/\\*(?~\\*/)\\*/", "x /* a * b */ */"), "2-13");
}

void test_possessive_interval ()
{
	// VS Code grammars have these: from 0 to 2 times, without backtracking
	OAK_ASSERT_EQ(first_match("x[0-9]{2,0}", "x123"), "0-3");
	OAK_ASSERT_EQ(first_match("[0-9]{2,0}2", "12"),   "none");
	OAK_ASSERT_EQ(first_match("[0-9]{0,2}2", "12"),   "0-2");
}

void test_character_types_are_unicode ()
{
	OAK_ASSERT_EQ(first_match("\\w+",         "é=1"),    "0-2");
	OAK_ASSERT_EQ(first_match("\\bin\\b",     "início"), "none");
	OAK_ASSERT_EQ(first_match("[[:alpha:]]+", "é=1"),    "0-2");
	OAK_ASSERT_EQ(first_match("\\h+",         "xyzAf9"), "3-6");
}

void test_code_point_sequence ()
{
	// The YAML grammar of VS Code has these. Onigmo took the spaces and digits literally.
	OAK_ASSERT_EQ(first_match("[\\x{41 43}]+", "B 4AC"), "3-5");
}

void test_end_anchors_with_not_end_string ()
{
	// The parser sets this option when a line ends with a newline
	for(auto option : { ONIG_OPTION_NONE, ONIG_OPTION_NOT_END_STRING })
	{
		OAK_ASSERT_EQ(first_match("\\w+\\Z",  "foo bar\n",   option), "4-7");
		OAK_ASSERT_EQ(first_match("\\w+\\Z",  "foo bar",     option), "4-7");
		OAK_ASSERT_EQ(first_match("\\w+\\Z",  "foo bar\n\n", option), "none");
		OAK_ASSERT_EQ(first_match("\\w+$",    "foo bar\n",   option), "4-7");
		OAK_ASSERT_EQ(first_match("[\\Z]",    "fooZ",        option), "3-4");
		OAK_ASSERT_EQ(first_match("\\\\Z",    "foo\\Z",      option), "3-5");
	}
	OAK_ASSERT_EQ(first_match("\\w+\\z", "foo bar"),                             "4-7");
	OAK_ASSERT_EQ(first_match("\\w+\\z", "foo bar", ONIG_OPTION_NOT_END_STRING), "none");
}

void test_begin_anchors ()
{
	OAK_ASSERT_EQ(first_match("\\Gfoo", "foo"),                                 "0-3");
	OAK_ASSERT_EQ(first_match("\\Gfoo", "foo", ONIG_OPTION_NOT_BEGIN_POSITION), "none");
	OAK_ASSERT_EQ(first_match("\\Afoo", "foo", ONIG_OPTION_NOT_BEGIN_STRING),   "none");
}

static std::string last_match (std::string const& ptrn, std::string const& subject, size_t from)
{
	auto const match = regexp::search(ptrn, subject.data(), subject.data() + subject.size(), subject.data() + from, subject.data());
	return match ? std::to_string(match.begin()) + "-" + std::to_string(match.end()) : "none";
}

void test_backward_search_ends_at_start ()
{
	OAK_ASSERT_EQ(last_match("foo",         "foo foo", 7), "4-7");
	OAK_ASSERT_EQ(last_match("foo",         "foo foo", 6), "0-3"); // not the one around the start
	OAK_ASSERT_EQ(last_match("foo",         "foo foo", 4), "0-3"); // nor the one after it
	OAK_ASSERT_EQ(last_match("foo",         "foo foo", 0), "none");
	OAK_ASSERT_EQ(last_match("o+",          "fooooo",  3), "2-3"); // a shorter match
	OAK_ASSERT_EQ(last_match("\"[^\"]*\"", "\"a\": \"b\"", 5), "0-3");
	OAK_ASSERT_EQ(last_match("\\w+\\G",     "foo bar", 7), "6-7"); // \\G is where the search starts
	OAK_ASSERT_EQ(last_match("\\b",         "foo bar", 4), "4-4");
	OAK_ASSERT_EQ(last_match("é+",          "aééb",    3), "1-3");
}

void test_excessive_backtracking_is_no_match ()
{
	std::string const subject(40, 'a');
	OAK_ASSERT_EQ(first_match("(?:a|a)+c", subject + "d"), "none");
}

void test_concurrent_compilation ()
{
	std::atomic<size_t> failures = 0;
	std::vector<std::thread> threads;
	for(size_t i = 0; i < 8; ++i)
	{
		threads.emplace_back([&failures]{
			for(size_t j = 0; j < 200; ++j)
			{
				std::string const subject = "foo  " + std::to_string(j);
				regexp::pattern_t const ptrn = "(?i)(?<=FOO\\s*)(?<n>" + std::to_string(j) + ")\\b";
				if(auto m = regexp::search(ptrn, subject); !m || m.captures().at("n") != std::to_string(j))
					++failures;
			}
		});
	}

	for(auto& thread : threads)
		thread.join();
	OAK_ASSERT_EQ(failures.load(), 0);
}
