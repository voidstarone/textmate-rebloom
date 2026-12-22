// Replaces check_open (by Robin Houston) in the LaTeX bundle: is a document open in an
// application? Options, output and exit codes are the same:
//
//     0   yes
//     1   the application is not running
//     2   it is, but the document is not open
//     3   it is, but can’t tell about the document
//   255   error

#import <AppKit/AppKit.h>

static int const kIsOpen = 0, kNotRunning = 1, kNotOpen = 2, kCannotTell = 3, kError = 255;

static int document_status (NSString* document, pid_t pid, bool silent)
{
	char name[255];
	if(![document getCString:name maxLength:sizeof(name) encoding:NSMacOSRomanStringEncoding])
	{
		if(!silent)
			fprintf(stderr, "check_open: Document name could not be encoded as MacRoman, or too long\n");
		return kCannotTell;
	}

	char const* const byPath =
		"'----':obj{form:enum('test'),want:type('docu'),seld:cmpd{relo:=,"
		"'obj1':obj{form:prop, want:type('prop'), seld:type('ppth'), from:exmn()},"
		"'obj2':TEXT(@)},from:null()}";
	char const* const byName = "'----':obj{form:enum('name'),want:type('docu'),seld:TEXT(@),from:null()}";

	AppleEvent event, reply;
	AEBuildError buildError;
	OSStatus err = AEBuildAppleEvent(kAECoreSuite, kAEDoObjectsExist, typeKernelProcessID, &pid, sizeof(pid), kAutoGenerateReturnID, kAnyTransactionID, &event, &buildError, name[0] == '/' ? byPath : byName, name);
	if(err != noErr)
	{
		fprintf(stderr, "check_open: AEBuildAppleEvent failed: error %d at pos %u\n", (int)buildError.fError, (unsigned)buildError.fErrorPos);
		return kError;
	}

	err = AESendMessage(&event, &reply, kAEWaitReply, kAEDefaultTimeout);
	AEDisposeDesc(&event);
	if(err != noErr)
	{
		fprintf(stderr, "check_open: Unexpected error: AESend failed (%d)\n", (int)err);
		return kError;
	}

	Boolean exists = false;
	err = AEGetParamPtr(&reply, keyDirectObject, typeBoolean, nullptr, &exists, sizeof(exists), nullptr);
	AEDisposeDesc(&reply);
	if(err != noErr)
	{
		if(!silent)
			fprintf(stderr, "check_open: Application appears not to understand request\n");
		return kCannotTell;
	}
	return exists ? kIsOpen : kNotOpen;
}

int main (int argc, char const* argv[])
{
	@autoreleasepool {
		bool quiet = false, silent = false;
		if(argc > 1 && argv[1][0] == '-')
		{
			std::string const option = argv[1];
			if(option == "-l")
			{
				for(NSRunningApplication* app in NSWorkspace.sharedWorkspace.runningApplications)
					printf("%d\t%s\n", app.processIdentifier, app.localizedName.UTF8String ?: "");
				return 0;
			}
			silent = option == "-s";
			quiet  = option == "-q" || silent;
			if(quiet || option == "--")
			{
				--argc;
				++argv;
			}
		}

		if(argc < 2 || argc > 3)
		{
			fprintf(stderr, "check_open: Usage: check_open [-q | -s] application [document]\n");
			return kError;
		}

		NSString* const name = @(argv[1]);
		int res = kNotRunning;
		for(NSRunningApplication* app in NSWorkspace.sharedWorkspace.runningApplications)
		{
			if(![app.localizedName isEqualToString:name])
				continue;
			res = argc == 3 ? document_status(@(argv[2]), app.processIdentifier, silent) : kIsOpen;
			break;
		}

		if(!quiet && res == kNotRunning)
			printf("Application '%s' not running\n", argv[1]);
		else if(!quiet && res == kNotOpen)
			printf("Document '%s' not open in application\n", argv[2]);
		return res;
	}
}
