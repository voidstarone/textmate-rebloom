#import "LSPLanguageIds.h"

static NSDictionary<NSString*, NSString*>* scopeToLanguageId ()
{
	static NSDictionary* map = @{
		@"source.php"           : @"php",
		@"source.c"             : @"c",
		@"source.c++"          : @"cpp",
		@"source.objc"          : @"objective-c",
		@"source.objc++"       : @"objective-cpp",
		@"source.js"            : @"javascript",
		@"source.ts"            : @"typescript",
		@"source.python"        : @"python",
		@"source.go"            : @"go",
		@"source.rust"          : @"rust",
		@"source.ruby"          : @"ruby",
		@"source.java"          : @"java",
		@"source.json"          : @"json",
		@"source.css"           : @"css",
		@"source.html"          : @"html",
		@"source.shell"         : @"shellscript",
		@"source.yaml"          : @"yaml",
		@"source.swift"         : @"swift",
		@"text.html.markdown"   : @"markdown",
	};
	return map;
}

NSString* LSPLanguageIdForScope (NSString* fileType)
{
	if(!fileType)
		return @"plaintext";

	NSDictionary* map = scopeToLanguageId();

	// Try progressively shorter scope prefixes for best match
	NSString* scope = fileType;
	while(scope.length > 0)
	{
		NSString* langId = map[scope];
		if(langId)
			return langId;

		NSRange lastDot = [scope rangeOfString:@"." options:NSBackwardsSearch];
		if(lastDot.location == NSNotFound)
			break;
		scope = [scope substringToIndex:lastDot.location];
	}

	// Fallback: strip "source." prefix and use remainder
	if([fileType hasPrefix:@"source."])
		return [fileType substringFromIndex:7];

	return @"plaintext";
}

NSString* LSPLanguageIdForExtension (NSString* ext)
{
	if(!ext.length)
		return @"plaintext";

	static NSDictionary* map = @{
		@"php"  : @"php",
		@"c"    : @"c",
		@"h"    : @"c",
		@"cc"   : @"cpp",
		@"cpp"  : @"cpp",
		@"cxx"  : @"cpp",
		@"hpp"  : @"cpp",
		@"m"    : @"objective-c",
		@"mm"   : @"objective-cpp",
		@"js"   : @"javascript",
		@"jsx"  : @"javascriptreact",
		@"ts"   : @"typescript",
		@"tsx"  : @"typescriptreact",
		@"py"   : @"python",
		@"go"   : @"go",
		@"rs"   : @"rust",
		@"rb"   : @"ruby",
		@"java" : @"java",
		@"json" : @"json",
		@"css"  : @"css",
		@"html" : @"html",
		@"htm"  : @"html",
		@"sh"   : @"shellscript",
		@"bash" : @"shellscript",
		@"zsh"  : @"shellscript",
		@"yaml" : @"yaml",
		@"yml"  : @"yaml",
		@"xml"  : @"xml",
		@"sql"  : @"sql",
		@"lua"  : @"lua",
		@"swift": @"swift",
		@"md"   : @"markdown",
		@"vue"  : @"vue",
		@"svelte": @"svelte",
		@"scss" : @"scss",
		@"less" : @"less",
		@"r"    : @"r",
		@"pl"   : @"perl",
		@"kt"   : @"kotlin",
		@"dart" : @"dart",
		@"ex"   : @"elixir",
		@"exs"  : @"elixir",
		@"erl"  : @"erlang",
		@"hs"   : @"haskell",
		@"toml" : @"toml",
		@"ini"  : @"ini",
		@"tf"   : @"terraform",
		@"dockerfile" : @"dockerfile",
	};

	NSString* langId = map[ext.lowercaseString];
	return langId ?: ext.lowercaseString;
}
