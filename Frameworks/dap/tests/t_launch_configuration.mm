#import <dap/DAPLaunchConfiguration.h>
#import <dap/DAPAdapter.h>

static DAPVariableContext* context ()
{
	DAPVariableContext* res = [DAPVariableContext new];
	res.workspaceFolder = @"/work/app";
	res.file            = @"/work/app/src/main.test.c";
	res.lineNumber      = 12;
	res.environment     = @{ @"MODE": @"fast", @"NESTED": @"${file}" };
	return res;
}

static NSArray<DAPLaunchConfiguration*>* parse (NSString* text, NSString** error = nil)
{
	return [DAPLaunchConfiguration configurationsWithData:[text dataUsingEncoding:NSUTF8StringEncoding] error:error];
}

static NSString* replaced (NSString* text, DAPVariableContext* variables, NSString** error = nil)
{
	DAPLaunchConfiguration* configuration = [[DAPLaunchConfiguration alloc] initWithDictionary:@{ @"name": @"a", @"type": @"lldb", @"program": text }];
	return [configuration configurationByReplacingVariables:variables error:error].dictionary[@"program"];
}

void test_launch_json_comments ()
{
	NSString* error;
	NSArray<DAPLaunchConfiguration*>* res = parse(@"{\n // comment\n \"version\": \"0.2.0\",\n \"configurations\": [\n /* one */ { \"name\": \"Run // it\", \"type\": \"lldb-dap\", \"request\": \"launch\", \"program\": \"http://x\", },\n { \"name\": \"Attach\", \"type\": \"lldb-dap\", \"request\": \"attach\" },\n ],\n}\n", &error);
	OAK_ASSERT_EQ(res.count, 2);
	OAK_ASSERT([res[0].name isEqualToString:@"Run // it"]);
	OAK_ASSERT([res[0].dictionary[@"program"] isEqualToString:@"http://x"]);
	OAK_ASSERT(!res[0].attaches);
	OAK_ASSERT(res[1].attaches);
}

void test_launch_json_malformed ()
{
	for(NSString* text in @[ @"", @"{", @"[]", @"7", @"{ \"configurations\": [ }" ])
	{
		NSString* error;
		OAK_ASSERT(!parse(text, &error));
		OAK_ASSERT(error.length);
	}
	OAK_ASSERT_EQ(parse(@"{}").count, 0);
	OAK_ASSERT_EQ(parse(@"{ \"configurations\": { } }").count, 0);
	OAK_ASSERT_EQ(parse(@"{ \"configurations\": [ 1, null, { \"name\": 7, \"type\": \"lldb\" }, { \"name\": \"no type\" } ] }").count, 0);
}

void test_launch_json_platform ()
{
	DAPLaunchConfiguration* res = parse(@"{ \"configurations\": [ { \"name\": \"a\", \"type\": \"lldb\", \"program\": \"p\", \"osx\": { \"program\": \"mac\" }, \"linux\": { \"program\": \"tux\" } } ] }").firstObject;
	OAK_ASSERT([res.requestArguments[@"program"] isEqualToString:@"mac"]);
	OAK_ASSERT(!res.requestArguments[@"osx"] && !res.requestArguments[@"linux"]);
}

void test_replace_variables ()
{
	NSDictionary* expected = @{
		@"${workspaceFolder}/build":     @"/work/app/build",
		@"${workspaceFolderBasename}":   @"app",
		@"${file}":                      @"/work/app/src/main.test.c",
		@"${fileBasename}":              @"main.test.c",
		@"${fileBasenameNoExtension}":   @"main.test",
		@"${fileExtname}":               @".c",
		@"${fileDirname}":               @"/work/app/src",
		@"${relativeFile}":              @"src/main.test.c",
		@"${relativeFileDirname}":       @"src",
		@"${lineNumber}":                @"12",
		@"${env:MODE}-${env:MISSING}.":  @"fast-.",
		@"${env:NESTED}":                @"${file}",
		@"${userHome}":                  NSHomeDirectory(),
		@"$HOME ${ {x}":                 @"$HOME ${ {x}",
	};
	for(NSString* text in expected)
		OAK_ASSERT([replaced(text, context()) isEqualToString:expected[text]]);
}

void test_replace_nested ()
{
	DAPLaunchConfiguration* configuration = [[DAPLaunchConfiguration alloc] initWithDictionary:@{ @"args": @[ @"${env:MODE}", @7 ], @"env": @{ @"A": @"${fileBasename}" }, @"stopOnEntry": @YES }];
	NSDictionary* res = [configuration configurationByReplacingVariables:context() error:nil].dictionary;
	OAK_ASSERT([res isEqual:(@{ @"args": @[ @"fast", @7 ], @"env": @{ @"A": @"main.test.c" }, @"stopOnEntry": @YES })]);
}

void test_unsupported_variables ()
{
	NSString* error;
	OAK_ASSERT(!replaced(@"${config:python.path} ${input:name} ${config:python.path}", context(), &error));
	OAK_ASSERT([error containsString:@"${config:python.path}, ${input:name},"]);
	OAK_ASSERT([error containsString:@"does not support"]);

	DAPVariableContext* untitled = context();
	untitled.file = nil;
	OAK_ASSERT(!replaced(@"${fileDirname}", untitled, &error));
	OAK_ASSERT([error containsString:@"not saved"]);
}

void test_pick_process ()
{
	DAPLaunchConfiguration* configuration = [[DAPLaunchConfiguration alloc] initWithDictionary:@{ @"request": @"attach", @"pid": @"${command:pickProcess}" }];
	OAK_ASSERT(configuration.needsProcessIdentifier);
	OAK_ASSERT(![configuration configurationByReplacingVariables:context() error:nil]);

	DAPVariableContext* variables = context();
	variables.processIdentifier = @"123";
	OAK_ASSERT([[configuration configurationByReplacingVariables:variables error:nil].dictionary[@"pid"] isEqual:@123]);
}

void test_ignored_settings ()
{
	// Variables in settings without effect don’t matter.
	DAPLaunchConfiguration* configuration = [[DAPLaunchConfiguration alloc] initWithDictionary:@{ @"preLaunchTask": @"${defaultBuildTask}", @"console": @"integratedTerminal", @"externalConsole": @NO, @"program": @"p" }];
	OAK_ASSERT([configuration.ignoredSettings isEqual:(@[ @"preLaunchTask", @"console" ])]);
	NSDictionary* arguments = [configuration configurationByReplacingVariables:context() error:nil].requestArguments;
	OAK_ASSERT([arguments isEqual:(@{ @"program": @"p", @"console": @"internalConsole" })]);
}

void test_microsoft_settings ()
{
	DAPLaunchConfiguration* configuration = [[DAPLaunchConfiguration alloc] initWithDictionary:@{ @"type": @"cppdbg", @"MIMode": @"lldb", @"stopAtEntry": @YES, @"environment": @[ @{ @"name": @"A", @"value": @"1" }, @{ @"value": @"x" } ] }];
	OAK_ASSERT([configuration.requestArguments isEqual:(@{ @"type": @"cppdbg", @"stopOnEntry": @YES, @"env": @{ @"A": @"1" }, @"console": @"internalConsole" })]);
}

void test_adapter ()
{
	auto adapter = [](NSDictionary* settings, NSString** error){
		return [DAPAdapter adapterForConfiguration:[[DAPLaunchConfiguration alloc] initWithDictionary:settings] workspaceFolder:@"/usr" searchPath:@"relative:/nowhere:/bin" installedCommands:@{ @"x": @[ @"sh", @"/ext/a.sh" ], @"lldb": @[ @"sh" ], @"gone": @[ @"no-such-program", @"a" ] } error:error];
	};

	NSString* error;
	DAPAdapter* res = adapter(@{ @"type": @"x", @"debugAdapter": @[ @"sh", @"-c", @"a b" ] }, &error);
	OAK_ASSERT([res.executable isEqualToString:@"/bin/sh"]);
	OAK_ASSERT([res.commandLine isEqualToString:@"/bin/sh -c “a b”"]);
	OAK_ASSERT([adapter(@{ @"type": @"x", @"debugAdapter": @"./bin/env" }, &error).executable isEqualToString:@"/usr/bin/env"]);

	for(id setting in @[ @[ ], @7, @[ @"sh", @7 ], @"no-such-adapter", @"/usr", @"/etc/hosts", @"" ])
	{
		error = nil;
		OAK_ASSERT(!adapter(@{ @"type": @"lldb", @"debugAdapter": setting }, &error));
		OAK_ASSERT(error.length);
	}

	OAK_ASSERT(!adapter(@{ @"type": @"python" }, &error));
	OAK_ASSERT([error containsString:@"python"]);

	OAK_ASSERT([adapter(@{ @"type": @"x" }, &error).commandLine isEqualToString:@"/bin/sh /ext/a.sh"]);
	OAK_ASSERT(![adapter(@{ @"type": @"lldb" }, &error).executable isEqualToString:@"/bin/sh"]);
	OAK_ASSERT(!adapter(@{ @"type": @"gone" }, &error));
	OAK_ASSERT([error containsString:@"no-such-program"]);
}

void test_python_child_processes ()
{
	for(NSString* type in @[ @"python", @"debugpy" ])
	{
		DAPLaunchConfiguration* configuration = [[DAPLaunchConfiguration alloc] initWithDictionary:@{ @"type": type, @"subProcess": @YES }];
		OAK_ASSERT([configuration.requestArguments[@"subProcess"] isEqual:@NO]);
		OAK_ASSERT([configuration.ignoredSettings isEqual:@[ @"subProcess" ]]);
	}
	OAK_ASSERT([[[DAPLaunchConfiguration alloc] initWithDictionary:@{ @"type": @"debugpy" }].ignoredSettings isEqual:@[ ]]);
	OAK_ASSERT([[DAPLaunchConfiguration alloc] initWithDictionary:@{ @"type": @"lldb" }].requestArguments[@"subProcess"] == nil);
}
