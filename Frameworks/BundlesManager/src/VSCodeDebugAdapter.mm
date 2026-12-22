#import "VSCodeDebugAdapter.h"
#import "VSCodeExtensionFolder.h"

struct known_adapter_t
{
	NSString* extension;           // in lowercase
	NSArray<NSString*>* types;
	NSString* bundledFile;         // relative to the extension’s folder, nil if the adapter is expected on PATH
	NSArray<NSString*>* command;   // which the bundled file is added to
};

// Checked to work on their own, over standard input and output. Not included are those that
//  - need the extension to complete the configuration, such as cortex-debug and bash-debug,
//  - are reached over the network, such as js-debug and Go’s Delve,
//  - may only be used with Microsoft’s products, such as cpptools and C#.
static std::vector<known_adapter_t> const& KnownAdapters ()
{
	static std::vector<known_adapter_t> const adapters = {
		{ @"dart-code.dart-code",   @[ @"dart" ],               nil,                                   @[ @"dart", @"debug_adapter" ] },
		{ @"elixir-lsp.elixir-ls",  @[ @"mix_task" ],           @"elixir-ls-release/debug_adapter.sh", @[ ]           },
		{ @"jakebecker.elixir-ls",  @[ @"mix_task" ],           @"elixir-ls-release/debug_adapter.sh", @[ ]           },
		{ @"ms-python.debugpy",     @[ @"debugpy", @"python" ], @"bundled/libs/debugpy/adapter",       @[ @"python3" ] },
		{ @"xdebug.php-debug",      @[ @"php" ],                @"out/phpDebug.js",                    @[ @"node" ]   },
	};
	return adapters;
}

static known_adapter_t const* KnownAdapter (NSString* identifier)
{
	for(auto const& adapter : KnownAdapters())
	{
		if([adapter.extension isEqualToString:identifier.lowercaseString])
			return &adapter;
	}
	return nullptr;
}

@implementation VSCodeDebugAdapter
{
	known_adapter_t const* _known;
	NSString* _folder;
}

+ (BOOL)isAdapterBundledWithExtension:(NSString*)identifier
{
	known_adapter_t const* known = KnownAdapter(identifier);
	return known && known->bundledFile;
}

+ (instancetype)adapterForExtension:(NSString*)identifier folder:(NSString*)folder
{
	known_adapter_t const* known = KnownAdapter(identifier);
	if(!known || (known->bundledFile && !folder.isAbsolutePath))
		return nil;

	VSCodeDebugAdapter* res = [[self alloc] init];
	res->_known  = known;
	res->_folder = folder;
	return res;
}

- (NSArray<NSString*>*)types
{
	return _known->types;
}

- (NSArray<NSString*>*)command
{
	if(!_known->bundledFile)
		return _known->command;

	NSString* folder = VSCodeNewestVersionFolder(_folder, _known->extension, _known->bundledFile);
	NSString* file   = [folder stringByAppendingPathComponent:_known->bundledFile];
	if(![NSFileManager.defaultManager fileExistsAtPath:file] || VSCodeFileLinksOutsideFolder(file, folder))
		return nil;
	return [_known->command arrayByAddingObject:file];
}
@end
