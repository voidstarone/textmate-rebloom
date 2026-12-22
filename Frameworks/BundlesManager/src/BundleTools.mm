#import "BundleTools.h"
#import <OakSystem/application.h>
#import <io/path.h>
#import <ns/ns.h>
#import <CommonCrypto/CommonDigest.h>
#import <copyfile.h>
#import <mutex>

static std::string const kOriginalSuffix = "-intel"; // also in CocoaDialog.mm
static std::string const kRuby4Attribute = "com.macromates.TextMate.ruby4";

std::vector<bundle_tool_t> const& intel_bundle_tools ()
{
	static std::vector<bundle_tool_t> const res =
	{
		{ "HTML.tmbundle/Support/bin/tidy",                                          "06e2b006b8fff7080cff2014ce03db050928d27f2f6a956543a25cf9eb02703f", 896592, "tidy" },
		{ "LaTeX.tmbundle/Support/bin/check_open",                                   "69ce275e64b5dbc5f26cb3e90efe326ced25f6badc97558e759bd07725292712", 13972, "check_open" },
		{ "Property List.tmbundle/Support/bin/pretty_plist",                         "83b1b02d677fde564af5c1e3c20dd8f72c76d66a97615139dc0387e89f6d74bd", 150656, "pretty_plist" },
		{ "Bundle Support.tmbundle/Support/shared/lib/osx/plist.bundle",             "b6f2edd8d8aa991db5eff5c150e80e096d504e41cd6fae6ecfa475174e1148ad", 75560, "plist.bundle" },
		{ "Bundle Support.tmbundle/Support/shared/lib/osx/keychain.bundle",          "16f73a9692540e86b18787d99c670856f2ded1d982fd423929af1bf54e4a515f", 96128, "keychain.bundle" },
		{ "Bundle Support.tmbundle/Support/shared/bin/CocoaDialog.app/Contents/MacOS/CocoaDialog", "35a61b8f437949c47d944446fce088e9f993ef82f1e1e9e7db351ab79f7a917e", 332704, "CocoaDialog", true },
	};
	return res;
}

static std::string sha256 (std::string const& path)
{
	NSData* data = [NSData dataWithContentsOfFile:to_ns(path)];
	if(!data)
		return NULL_STR;

	unsigned char digest[CC_SHA256_DIGEST_LENGTH];
	CC_SHA256(data.bytes, (CC_LONG)data.length, digest);

	std::string res;
	for(unsigned char byte : digest)
	{
		char hex[3];
		snprintf(hex, sizeof(hex), "%02x", byte);
		res += hex;
	}
	return res;
}

static bool is_arm64 (std::string const& path)
{
	NSArray* architectures = CFBridgingRelease(CFBundleCopyExecutableArchitecturesForURL((__bridge CFURLRef)[NSURL fileURLWithPath:to_ns(path)]));
	return [architectures containsObject:@(NSBundleExecutableArchitectureARM64)];
}

// Without extended attributes, so that nothing is quarantined because TextMate was.
static bool copy (std::string const& from, std::string const& to)
{
	if(copyfile(from.c_str(), to.c_str(), nullptr, COPYFILE_DATA|COPYFILE_STAT|COPYFILE_RECURSIVE|COPYFILE_NOFOLLOW_SRC) == 0)
		return true;
	os_log_error(OS_LOG_DEFAULT, "copyfile(%{public}s, %{public}s): %{darwin.errno}d", from.c_str(), to.c_str(), errno);
	return false;
}

static bool move (std::string const& from, std::string const& to)
{
	if(rename(from.c_str(), to.c_str()) == 0)
		return true;
	os_log_error(OS_LOG_DEFAULT, "rename(%{public}s, %{public}s): %{darwin.errno}d", from.c_str(), to.c_str(), errno);
	return false;
}

static void remove_item (std::string const& path)
{
	[NSFileManager.defaultManager removeItemAtPath:to_ns(path) error:nil];
}

std::vector<std::string> replace_bundle_tools (std::string const& bundlesFolder, std::string const& toolsFolder, std::vector<bundle_tool_t> const& tools)
{
	std::vector<std::string> res;
	for(auto const& tool : tools)
	{
		std::string const path        = path::join(bundlesFolder, tool.path);
		std::string const replacement = path::join(toolsFolder, tool.replacement);

		struct stat buf;
		if(lstat(path.c_str(), &buf) != 0 || !S_ISREG(buf.st_mode) || buf.st_size != tool.size || sha256(path) != tool.sha256)
			continue;

		// Renamed into place, so that there is always a complete file, and as macOS
		// remembers the signature of the old one if its contents are changed.
		std::string const temporary = path + ".new";
		remove_item(temporary);
		if(copy(replacement, temporary) && (!tool.keepOriginal || copy(path, path + kOriginalSuffix)) && move(temporary, path))
		{
			os_log(OS_LOG_DEFAULT, "Replaced Intel-only %{public}s", path.c_str());
			res.push_back(path);
		}
		else
		{
			remove_item(temporary);
		}
	}
	return res;
}

bool install_ruby18 (std::string const& rubyFolder, std::string const& toolsFolder)
{
	std::string const source      = path::join(toolsFolder, "Ruby/1.8.7");
	std::string const destination = path::join(rubyFolder, "1.8.7");
	if(!path::exists(path::join(source, "bin/ruby")) || is_arm64(path::join(destination, "bin/ruby")))
		return false;

	std::string const temporary = destination + ".new";
	remove_item(temporary);
	if(!path::make_dir(rubyFolder) || !copy(source, temporary))
	{
		remove_item(temporary);
		return false;
	}

	std::string backup = NULL_STR;
	if(path::exists(destination))
	{
		backup = destination + kOriginalSuffix;
		for(size_t i = 2; path::exists(backup); ++i)
			backup = destination + kOriginalSuffix + "-" + std::to_string(i);
		if(!move(destination, backup))
		{
			remove_item(temporary);
			return false;
		}
	}

	if(!move(temporary, destination))
	{
		if(backup != NULL_STR)
			move(backup, destination);
		remove_item(temporary);
		return false;
	}
	os_log(OS_LOG_DEFAULT, "Installed Ruby 1.8.7 for arm64 in %{public}s", destination.c_str());
	return true;
}

std::vector<std::string> update_ruby4_bundles (std::string const& bundlesFolder, std::string const& filesFolder, std::string const& originalsPath)
{
	struct file_t { std::string path, original; };
	std::vector<std::pair<std::string, std::vector<file_t>>> bundles;

	std::string const originals = path::content(originalsPath);
	if(originals == NULL_STR)
		return { };

	std::istringstream stream(originals);
	for(std::string line; std::getline(stream, line); )
	{
		std::string::size_type const space = line.find(' '), slash = line.find('/');
		if(space == std::string::npos || slash == std::string::npos || slash < space)
			continue;
		std::string const bundle = line.substr(space + 1, slash - space - 1);
		if(bundles.empty() || bundles.back().first != bundle)
			bundles.push_back({ bundle, { } });
		bundles.back().second.push_back({ line.substr(space + 1), line.substr(0, space) });
	}

	std::vector<std::string> res;
	for(auto const& [bundle, files] : bundles)
	{
		if(!path::exists(path::join(bundlesFolder, bundle)))
			continue;

		std::vector<std::pair<std::string, std::string>> changes; // path, checksum of new contents
		for(auto const& file : files)
		{
			std::string const path     = path::join(bundlesFolder, file.path);
			std::string const current  = path::exists(path) ? sha256(path) : "-";
			std::string const replaced = sha256(path::join(filesFolder, file.path));
			if(current == replaced)
				continue;

			// The attribute is for files from another version of TextMate
			if(replaced == NULL_STR || (current != file.original && current != path::get_attr(path, kRuby4Attribute)))
			{
				os_log(OS_LOG_DEFAULT, "Not updated for Ruby 4, as it was changed: %{public}s", path.c_str());
				return res;
			}
			changes.push_back({ file.path, replaced });
		}

		// Files that others need are added before those are changed
		std::stable_partition(changes.begin(), changes.end(), [&](auto const& change){ return !path::exists(path::join(bundlesFolder, change.first)); });
		for(auto const& [file, checksum] : changes)
		{
			std::string const path      = path::join(bundlesFolder, file);
			std::string const temporary = path + ".new";
			remove_item(temporary);
			bool ok = path::make_dir(path::parent(path)) && copy(path::join(filesFolder, file), temporary);
			if(ok)
				path::set_attr(temporary, kRuby4Attribute, checksum);
			if(!ok || !move(temporary, path))
			{
				remove_item(temporary);
				return res;
			}
			res.push_back(path);
		}
		if(!changes.empty())
			os_log(OS_LOG_DEFAULT, "Updated %{public}s for Ruby 4", bundle.c_str());
	}
	return res;
}

void update_bundle_tools ()
{
	static std::mutex mutex;
	std::lock_guard<std::mutex> lock(mutex);

	std::string const tools = oak::application_t::path("Contents/Resources/BundleTools");
	if(!path::exists(tools)) // not part of Intel builds
		return;
	replace_bundle_tools(oak::application_t::support("Managed/Bundles"), tools);
	install_ruby18(oak::application_t::support("Ruby"), tools);
	if(path::exists(path::join(tools, "Ruby/4.1/bin/ruby")))
		update_ruby4_bundles(oak::application_t::support("Managed/Bundles"), path::join(tools, "Ruby4Bundles/files"), path::join(tools, "Ruby4Bundles/originals.txt"));
}
