#ifndef BUNDLE_TOOLS_H_7QK2MZ4D
#define BUNDLE_TOOLS_H_7QK2MZ4D

#include <string>
#include <vector>

// Some of the default bundles come with tools for Intel only, and most use a Ruby 1.8
// that they download, which is for Intel too. These stop working in macOS 28, which has
// no Rosetta for them. TextMate has arm64 versions, and puts them where the bundles look.

struct bundle_tool_t
{
	std::string path;          // relative to the folder with bundles
	std::string sha256;        // of the file to replace, so that a fixed or changed one is left alone
	off_t size;                // of the same
	std::string replacement;   // relative to the folder with our tools
	bool keepOriginal = false; // as «path»-intel, for what the replacement leaves to it
};

std::vector<bundle_tool_t> const& intel_bundle_tools ();

// Returns the paths of those that were replaced.
std::vector<std::string> replace_bundle_tools (std::string const& bundlesFolder, std::string const& toolsFolder, std::vector<bundle_tool_t> const& tools = intel_bundle_tools());

// Installs to «rubyFolder»/1.8.7, unless what is there runs on arm64. If it is for Intel,
// it is kept as 1.8.7-intel, since the user may have added gems.
bool install_ruby18 (std::string const& rubyFolder, std::string const& toolsFolder);

// Some versions of TextMate come with Ruby 4, and with changes to bundles so that they use it.
// These are in «filesFolder», and the changed files’ original checksums in «originalsPath», with
// one “«sha256» «path»” per line, or “-” for files that are added.
//
// A bundle is only changed if none of these files has other contents, so that it never gets half
// of the changes. As later ones can need the earlier ones, that also ends the update.
std::vector<std::string> update_ruby4_bundles (std::string const& bundlesFolder, std::string const& filesFolder, std::string const& originalsPath);

// All of the above, for the user’s managed bundles. Can be called from any thread.
void update_bundle_tools ();

#endif /* end of include guard: BUNDLE_TOOLS_H_7QK2MZ4D */
