#include <encoding/classifier.h>
#include <test/jail.h>

static std::string const kLatin1Text = "caf\xE9 na\xEFve caf\xE9 \xFC" "ber plain words";
static std::string const kMacText    = "caf\x8E na\x95ve \x9F" "ber";

static void learn (encoding::classifier_t& classifier, std::string const& text, std::string const& charset)
{
	classifier.learn(text.data(), text.data() + text.size(), charset);
}

static double probability (encoding::classifier_t const& classifier, std::string const& text, std::string const& charset)
{
	return classifier.probability(text.data(), text.data() + text.size(), charset);
}

static encoding::classifier_t trained_classifier ()
{
	encoding::classifier_t res;
	learn(res, kLatin1Text, "ISO-8859-1");
	learn(res, kMacText, "MACINTOSH");
	return res;
}

static NSData* legacy_archive (NSDictionary* words)
{
	NSDictionary* root = @{ @"version": @1, @"charsets": @{ @"ISO-8859-1": @{ @"words": words, @"bytes": @{ @0xE9: @2 } } } };
	return [NSKeyedArchiver archivedDataWithRootObject:root requiringSecureCoding:YES error:nil];
}

void test_round_trip ()
{
	test::jail_t jail;
	encoding::classifier_t const src = trained_classifier();
	src.save(jail.path("db"));

	encoding::classifier_t dst;
	dst.load(jail.path("db"));
	OAK_ASSERT(src == dst);
	OAK_ASSERT_EQ(dst.charsets().size(), 2);
	OAK_ASSERT_EQ(probability(dst, kLatin1Text, "ISO-8859-1"), probability(src, kLatin1Text, "ISO-8859-1"));
	OAK_ASSERT_LT(probability(dst, kLatin1Text, "MACINTOSH"), probability(dst, kLatin1Text, "ISO-8859-1"));
}

void test_round_trip_empty ()
{
	test::jail_t jail;
	encoding::classifier_t().save(jail.path("db"));

	encoding::classifier_t dst = trained_classifier();
	dst.load(jail.path("db"));
	OAK_ASSERT(dst == encoding::classifier_t());
}

void test_damaged_files_are_ignored ()
{
	test::jail_t jail;
	encoding::classifier_t const src = trained_classifier();
	src.save(jail.path("db"));
	NSData* data = [NSData dataWithContentsOfFile:@(jail.path("db").c_str())];

	for(NSUInteger len = 0; len < data.length; ++len)
	{
		[[data subdataWithRange:NSMakeRange(0, len)] writeToFile:@(jail.path("bad").c_str()) atomically:NO];
		encoding::classifier_t dst;
		dst.load(jail.path("bad"));
		OAK_ASSERT(dst == encoding::classifier_t());
	}

	// Size of the first charset name is beyond the end of the file
	NSMutableData* huge = [data mutableCopy];
	memset((char*)huge.mutableBytes + 16, 0xFF, 8);
	[huge writeToFile:@(jail.path("bad").c_str()) atomically:NO];
	encoding::classifier_t dst;
	dst.load(jail.path("bad"));
	OAK_ASSERT(dst == encoding::classifier_t());
}

void test_load_legacy ()
{
	test::jail_t jail;
	NSData* word = [NSData dataWithBytes:"caf\xE9" length:4];
	[legacy_archive(@{ word: @2, @"\u00FCber": @1 }) writeToFile:@(jail.path("old").c_str()) atomically:NO];

	encoding::classifier_t classifier;
	classifier.load_legacy(jail.path("old"));
	OAK_ASSERT_EQ(classifier.charsets().size(), 1);
	OAK_ASSERT_EQ(probability(classifier, "caf\xE9", "ISO-8859-1"), 1);

	classifier.save(jail.path("new"));
	encoding::classifier_t dst;
	dst.load(jail.path("new"));
	OAK_ASSERT(classifier == dst);
}

void test_large_legacy_file_is_skipped ()
{
	test::jail_t jail;
	[legacy_archive(@{ [NSMutableData dataWithLength:2*1024*1024]: @1 }) writeToFile:@(jail.path("old").c_str()) atomically:NO];

	encoding::classifier_t classifier;
	classifier.load_legacy(jail.path("old"));
	OAK_ASSERT(classifier.charsets().empty());
}
