#include <regexp/regexp.h>
#include <regexp/find.h>

// These take exponential time unless dead ends are recorded, see vendor/Oniguruma/dead-ends.patch.
// The engine gives up after ten million steps, which looks like no match, so what matters most
// is that matches are found after going through many dead ends.

static std::string const kLetters(60, 'a');

void test_match_after_dead_ends ()
{
	std::string const subject = kLetters + "! aaa"; // the match points into it
	regexp::match_t const m = regexp::search("(a+)+$", subject);
	OAK_ASSERT(m);
	OAK_ASSERT_EQ(m.begin(), 62);
	OAK_ASSERT_EQ(m.end(),   65);
	OAK_ASSERT_EQ(m[1], "aaa");
}

void test_later_alternative_after_dead_ends ()
{
	std::string const subject = kLetters + "!"; // the match points into it
	regexp::match_t const m = regexp::search("\\A(?:((?:a|aa)+)b|(a+)(!))", subject);
	OAK_ASSERT(m);
	OAK_ASSERT(!m.did_match(1));
	OAK_ASSERT_EQ(m[2], kLetters);
	OAK_ASSERT_EQ(m[3], "!");
}

void test_dead_ends_and_look_around ()
{
	// The groups backtrack for each position, which must not be mistaken for dead ends
	std::string const subject = kLetters + "!"; // the match points into it
	regexp::match_t const m = regexp::search("\\A(?:(?:a|aa)(?=a*+!)(?!a*b)(?<=a)(?>a|b|))+x|!\\z", subject);
	OAK_ASSERT(m);
	OAK_ASSERT_EQ(m.begin(), 60);

	OAK_ASSERT(regexp::search("\\A(?:(?:a|aa)(?=a*+!))+!", subject));
}

void test_dead_ends_with_back_reference ()
{
	// What the group captured decides here, so the same place can succeed later
	std::string const subject = "aaaaaaaaaaaaaaaabaac"; // the match points into it
	regexp::match_t const m = regexp::search("\\A(a+)(?:a|aa)*b\\1c", subject);
	OAK_ASSERT(m);
	OAK_ASSERT_EQ(m[1], "aa");
}

void test_find_after_dead_ends ()
{
	std::string const text = kLetters + "!\naaa\n" + kLetters + "?\naa\n";
	std::vector<std::pair<size_t, size_t>> res;
	find::find_t f("(a+)+$", find::regular_expression);
	f.each_match(text.data(), text.size(), false, [&res](std::pair<size_t, size_t> const& m, std::map<std::string, std::string> const&){ res.push_back(m); });

	OAK_ASSERT_EQ(res.size(), 2);
	OAK_ASSERT_EQ(text.substr(res[0].first, res[0].second - res[0].first), "aaa");
	OAK_ASSERT_EQ(text.substr(res[1].first, res[1].second - res[1].first), "aa");
}
