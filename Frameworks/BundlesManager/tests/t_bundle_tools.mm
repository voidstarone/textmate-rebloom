#import "../src/BundleTools.h"
#import <io/path.h>
#import <test/jail.h>
#import <copyfile.h>
#import <sys/xattr.h>

void test_replace_bundle_tools ()
{
	test::jail_t jail;
	jail.set_content("tools/one", "new one");
	jail.set_content("tools/two", "new two");
	jail.set_content("bundles/A/bin/one", "old");
	jail.set_content("bundles/A/bin/two", "old");
	jail.set_content("bundles/A/bin/changed", "olD");
	chmod(jail.path("tools/one").c_str(), 0755);
	setxattr(jail.path("tools/one").c_str(), "com.apple.quarantine", "x", 1, 0, 0);

	std::string const old = "cba06b5736faf67e54b07b561eae94395e774c517a7d910a54369e1263ccfbd4";
	std::vector<bundle_tool_t> const tools =
	{
		{ "A/bin/one",     old, 3, "one"       },
		{ "A/bin/two",     old, 3, "two", true },
		{ "A/bin/changed", old, 3, "one"       },
		{ "B/bin/missing", old, 3, "one"       },
	};

	auto const replaced = replace_bundle_tools(jail.path("bundles"), jail.path("tools"), tools);
	OAK_ASSERT_EQ(replaced.size(), 2);
	OAK_ASSERT_EQ(path::content(jail.path("bundles/A/bin/one")), "new one");
	OAK_ASSERT_EQ(path::content(jail.path("bundles/A/bin/two")), "new two");
	OAK_ASSERT_EQ(path::content(jail.path("bundles/A/bin/changed")), "olD");
	OAK_ASSERT(!path::exists(jail.path("bundles/B")));

	OAK_ASSERT(path::is_executable(jail.path("bundles/A/bin/one")));
	OAK_ASSERT_EQ(getxattr(jail.path("bundles/A/bin/one").c_str(), "com.apple.quarantine", nullptr, 0, 0, 0), -1);

	OAK_ASSERT(!path::exists(jail.path("bundles/A/bin/one-intel")));
	OAK_ASSERT_EQ(path::content(jail.path("bundles/A/bin/two-intel")), "old");

	OAK_ASSERT_EQ(replace_bundle_tools(jail.path("bundles"), jail.path("tools"), tools).size(), 0);
}

void test_replace_bundle_tools_without_replacement ()
{
	test::jail_t jail;
	jail.set_content("bundles/one", "old");
	std::vector<bundle_tool_t> const tools = { { "one", "cba06b5736faf67e54b07b561eae94395e774c517a7d910a54369e1263ccfbd4", 3, "one" } };
	OAK_ASSERT_EQ(replace_bundle_tools(jail.path("bundles"), jail.path("tools"), tools).size(), 0);
	OAK_ASSERT_EQ(path::content(jail.path("bundles/one")), "old");
	OAK_ASSERT(!path::exists(jail.path("bundles/one.new")));
}

void test_install_ruby18 ()
{
	test::jail_t jail;
	jail.set_content("tools/Ruby/1.8.7/lib/ruby/1.8/set.rb", "new");
	path::make_dir(jail.path("tools/Ruby/1.8.7/bin"));
	OAK_ASSERT_EQ(copyfile("/usr/bin/true", jail.path("tools/Ruby/1.8.7/bin/ruby").c_str(), nullptr, COPYFILE_DATA|COPYFILE_STAT), 0);

	// There is none
	OAK_ASSERT(install_ruby18(jail.path("Ruby"), jail.path("tools")));
	OAK_ASSERT_EQ(path::content(jail.path("Ruby/1.8.7/lib/ruby/1.8/set.rb")), "new");
	OAK_ASSERT(!path::exists(jail.path("Ruby/1.8.7-intel")));

	// It can’t run on arm64: kept as a backup, each time
	for(std::string const backup : { "Ruby/1.8.7-intel", "Ruby/1.8.7-intel-2" })
	{
		jail.set_content("Ruby/1.8.7/bin/ruby", "not for arm64");
		jail.set_content("Ruby/1.8.7/lib/gem.rb", backup);
		OAK_ASSERT(install_ruby18(jail.path("Ruby"), jail.path("tools")));
		OAK_ASSERT_EQ(path::content(jail.path(backup + "/lib/gem.rb")), backup);
		OAK_ASSERT(!path::exists(jail.path("Ruby/1.8.7/lib/gem.rb")));
	}
	OAK_ASSERT(!path::exists(jail.path("Ruby/1.8.7.new")));

	// No Ruby to install
	OAK_ASSERT(!install_ruby18(jail.path("Other"), jail.path("missing")));
	OAK_ASSERT(!path::exists(jail.path("Other")));
}

void test_update_ruby4_bundles ()
{
	std::string const old = "cba06b5736faf67e54b07b561eae94395e774c517a7d910a54369e1263ccfbd4";

	test::jail_t jail;
	jail.set_content("originals.txt", old + " A/lib/one\n- A/bin/added\n" + old + " B/two\n" + old + " C/three\n");
	jail.set_content("files/A/lib/one",   "new one");
	jail.set_content("files/A/bin/added", "added");
	jail.set_content("files/B/two",       "new two");
	jail.set_content("files/C/three",     "new three");
	chmod(jail.path("files/A/bin/added").c_str(), 0755);

	auto const update = [&]{ return update_ruby4_bundles(jail.path("bundles"), jail.path("files"), jail.path("originals.txt")).size(); };

	// B is not installed
	jail.set_content("bundles/A/lib/one", "old");
	jail.set_content("bundles/C/three",   "old");
	OAK_ASSERT_EQ(update(), 3);
	OAK_ASSERT_EQ(path::content(jail.path("bundles/A/lib/one")), "new one");
	OAK_ASSERT(path::is_executable(jail.path("bundles/A/bin/added")));
	OAK_ASSERT_EQ(path::content(jail.path("bundles/C/three")), "new three");
	OAK_ASSERT(!path::exists(jail.path("bundles/B")));
	OAK_ASSERT_EQ(update(), 0);

	// What an earlier version put there is updated
	jail.set_content("files/A/lib/one", "newer one");
	OAK_ASSERT_EQ(update(), 1);
	OAK_ASSERT_EQ(path::content(jail.path("bundles/A/lib/one")), "newer one");

	// A download replaced it
	path::remove(jail.path("bundles/A"));
	jail.set_content("bundles/A/lib/one", "old");
	OAK_ASSERT_EQ(update(), 2);
}

void test_update_ruby4_bundles_changed_by_user ()
{
	std::string const old = "cba06b5736faf67e54b07b561eae94395e774c517a7d910a54369e1263ccfbd4";

	test::jail_t jail;
	jail.set_content("originals.txt", old + " A/one\n" + old + " A/two\n" + old + " B/three\n");
	for(std::string const file : { "A/one", "A/two", "B/three" })
	{
		jail.set_content("files/" + file, "new");
		jail.set_content("bundles/" + file, file == "A/two" ? "olD" : "old");
	}

	OAK_ASSERT_EQ(update_ruby4_bundles(jail.path("bundles"), jail.path("files"), jail.path("originals.txt")).size(), 0);
	OAK_ASSERT_EQ(path::content(jail.path("bundles/A/one")), "old");
	OAK_ASSERT_EQ(path::content(jail.path("bundles/A/two")), "olD");
	OAK_ASSERT_EQ(path::content(jail.path("bundles/B/three")), "old");
	OAK_ASSERT_EQ(update_ruby4_bundles(jail.path("bundles"), jail.path("files"), jail.path("missing")).size(), 0);
}
