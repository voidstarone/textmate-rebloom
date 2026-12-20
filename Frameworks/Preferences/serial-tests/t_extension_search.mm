#import "support.h"
#import "fake_registry.h"
#import "../src/ExtensionResultsViewController.h"
#import "../src/ListMessageView.h"
#import <test/jail.h>

// Not the whole test is on the main thread, as delays need it to be free.
static void OnMain (void(^block)())
{
	__block std::exception_ptr exception;
	dispatch_sync(dispatch_get_main_queue(), ^{
		try { block(); } catch(...) { exception = std::current_exception(); }
	});
	if(exception)
		std::rethrow_exception(exception);
}

static bool WaitUntil (BOOL(^condition)())
{
	__block BOOL res = NO;
	for(int i = 0; i < 500 && !res; ++i)
	{
		OnMain(^{ res = condition(); });
		if(!res)
			usleep(10000);
	}
	return res;
}

struct page_t
{
	page_t ()
	{
		OnMain(^{
			[NSUserDefaults.standardUserDefaults removeObjectForKey:kUserDefaultsOnlySearchInstalledExtensionsKey];
			[BundlesSource() setValue:@[ ] forKey:@"bundles"];
			make();
		});
	}

	~page_t ()
	{
		OnMain(^{
			[NSUserDefaults.standardUserDefaults removeObjectForKey:kUserDefaultsOnlySearchInstalledExtensionsKey];
			[BundlesSource() setValue:@[ ] forKey:@"bundles"];
		});
	}

	void make ()
	{
		registry   = [[FakeRegistry alloc] init];
		controller = [[VSCodeExtensionsViewController alloc] initWithBundlesSource:BundlesSource() registry:registry installHandler:^(NSString* path, NSString* identifier, void(^done)(NSArray<Bundle*>*)){ }];
		controller.search.delay = 0.02;
		controller.view.frame   = NSMakeRect(0, 0, 720, 450);
		[controller.view layoutSubtreeIfNeeded];
	}

	void type (NSString* text)
	{
		controller.searchField.stringValue = text;
		[controller.searchField sendAction:controller.searchField.action to:controller.searchField.target];
	}

	ExtensionResultCell* cell (NSInteger row)
	{
		return [controller.resultsViewController.tableView viewAtColumn:0 row:row makeIfNecessary:YES];
	}

	FakeRegistry* registry;
	VSCodeExtensionsViewController* controller;
};

void test_typing_is_debounced ()
{
	__block FakeRegistry* registry;
	__block ExtensionSearch* search;
	OnMain(^{
		registry = [[FakeRegistry alloc] init];
		search   = [[ExtensionSearch alloc] initWithRegistry:registry];
		search.delay = 0.1;
		for(NSString* text in @[ @"z", @"zi", @" zig ", @"zig" ])
			search.text = text;
		OAK_ASSERT_EQ(registry.requests.count, 0);
		OAK_ASSERT(search.state == ExtensionSearchStateSearching);
	});
	OAK_ASSERT(WaitUntil(^{ return (BOOL)(registry.requests.count > 0); }));
	OnMain(^{
		OAK_ASSERT_EQ(to_s([registry.requests componentsJoinedByString:@" "]), "zig@0");
		registry.replies[0](Page(@[ ]), nil);
		OAK_ASSERT(search.state == ExtensionSearchStateResults);
		OAK_ASSERT_EQ(search.results.count, 0);
	});
}

void test_outdated_requests_are_cancelled_and_ignored ()
{
	__block FakeRegistry* registry;
	__block ExtensionSearch* search;
	OnMain(^{
		registry = [[FakeRegistry alloc] init];
		search   = [[ExtensionSearch alloc] initWithRegistry:registry];
		search.delay = 0;
		search.text  = @"old";
	});
	OAK_ASSERT(WaitUntil(^{ return (BOOL)(registry.requests.count == 1); }));
	OnMain(^{
		search.text = @"new";
		OAK_ASSERT(registry.progresses[0].isCancelled);
	});
	OAK_ASSERT(WaitUntil(^{ return (BOOL)(registry.requests.count == 2); }));
	OnMain(^{
		registry.replies[0](Page(@[ Available(@"a", @"old") ]), nil); // late
		OAK_ASSERT(search.state == ExtensionSearchStateSearching);
		registry.replies[1](Page(@[ Available(@"a", @"new") ]), nil);
		OAK_ASSERT_EQ(to_s(search.results[0].identifier), "a.new");
		registry.replies[0](nil, RegistryError(VSCodeExtensionRegistryErrorServer));
		OAK_ASSERT(search.state == ExtensionSearchStateResults && !search.error);

		search.text = @"";
		OAK_ASSERT(search.state == ExtensionSearchStateIdle);
		OAK_ASSERT_EQ(search.results.count, 0);
	});
}

void test_paging ()
{
	__block FakeRegistry* registry;
	__block ExtensionSearch* search;
	OnMain(^{
		registry = [[FakeRegistry alloc] init];
		search   = [[ExtensionSearch alloc] initWithRegistry:registry];
		search.delay = 0;
		search.text  = @"x";
		[search loadMore]; // too early
	});
	OAK_ASSERT(WaitUntil(^{ return (BOOL)(registry.requests.count == 1); }));
	OnMain(^{
		registry.replies[0](Page(@[ Available(@"a", @"one"), Available(@"a", @"two") ], 2), nil);
		[search loadMore];
		[search loadMore];
		OAK_ASSERT_EQ(to_s([registry.requests componentsJoinedByString:@" "]), "x@0 x@2");
		OAK_ASSERT(search.isLoadingMore);

		registry.replies[1](nil, RegistryError(VSCodeExtensionRegistryErrorRateLimited));
		OAK_ASSERT_EQ(search.results.count, 2); // kept
		OAK_ASSERT(search.error);
		[search loadMore]; // scrolling does not repeat what failed
		OAK_ASSERT_EQ(registry.requests.count, 2);
		[search retry];
		OAK_ASSERT_EQ(registry.requests.count, 3);

		registry.replies[2](Page(@[ Available(@"A", @"Two"), Available(@"a", @"three") ]), nil);
		OAK_ASSERT_EQ(to_s([[search.results valueForKey:@"identifier"] componentsJoinedByString:@" "]), "a.one a.two a.three");
		[search loadMore];
		OAK_ASSERT_EQ(registry.requests.count, 3);
	});
}

void test_installer ()
{
	test::jail_t jail;
	NSURL* folder = [NSURL fileURLWithPath:to_ns(jail.path("downloads")) isDirectory:YES];
	auto leftovers = [folder](){ return [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder.path error:nil].count; };
	OnMain(^{
		FakeRegistry* registry = [[FakeRegistry alloc] init];
		__block NSString* installed;
		__block void(^done)(NSArray<Bundle*>*);
		ExtensionInstaller* installer = [[ExtensionInstaller alloc] initWithRegistry:registry installHandler:^(NSString* path, NSString* identifier, void(^handler)(NSArray<Bundle*>*)){
			OAK_ASSERT([NSFileManager.defaultManager fileExistsAtPath:path]);
			installed = [NSString stringWithFormat:@"%@ %@", path.lastPathComponent, identifier];
			done      = handler;
		}];
		installer.temporaryDirectory = folder;

		VSCodeRegistryExtension* extension = Available(@"Test", @"Foo");
		[installer install:extension];
		[installer install:extension];
		OAK_ASSERT_EQ(registry.downloads.count, 1);
		OAK_ASSERT([installer installationOf:extension].phase == ExtensionInstallPhaseDownloading);
		registry.downloadReplies[0](nil);
		OAK_ASSERT_EQ(to_s(installed), "test.foo.vsix test.foo");
		OAK_ASSERT([installer installationOf:extension].phase == ExtensionInstallPhaseConverting);
		OAK_ASSERT_EQ(leftovers(), 1);
		done(@[ ]); // also when the user declined
		OAK_ASSERT([installer installationOf:extension] == nil);
		OAK_ASSERT_EQ(leftovers(), 0);

		installed = nil;
		[installer install:extension];
		registry.downloadReplies[1](RegistryError(VSCodeExtensionRegistryErrorDamaged));
		OAK_ASSERT([installer installationOf:extension].phase == ExtensionInstallPhaseFailed);
		OAK_ASSERT_EQ(leftovers(), 0);

		[installer install:extension]; // again
		[installer cancel:extension];
		OAK_ASSERT(registry.downloads[2].isCancelled);
		registry.downloadReplies[2]([NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]);
		OAK_ASSERT([installer installationOf:extension] == nil);
		OAK_ASSERT_EQ(leftovers(), 0);
		OAK_ASSERT(installed == nil);
	});
}

void test_only_searching_installed ()
{
	page_t page;
	page_t* p = &page;
	OnMain(^{
		fixture_t f;
		ListBundle(f.bundle("Zig Language", "ziglang.vscode-zig"), nil);
		ListBundle(f.bundle("Python", "ms-python.python"), nil);

		// Nothing is typed
		OAK_ASSERT_EQ(p->controller.onlyInstalledCheckbox.state, NSControlStateValueOff);
		OAK_ASSERT(p->controller.resultsViewController.view.hidden);
		OAK_ASSERT_EQ(p->controller.arrangedBundles.count, 2);

		[p->controller.onlyInstalledCheckbox performClick:nil];
		p->type(@"zig");
		OAK_ASSERT(p->controller.resultsViewController.view.hidden);
		OAK_ASSERT_EQ(p->controller.arrangedBundles.count, 1);
		p->type(@"nothing");
		OAK_ASSERT_EQ(to_s(p->controller.emptyMessage), "No Installed Extensions Match “nothing”");
	});
	usleep(100000);
	OnMain(^{
		OAK_ASSERT_EQ(p->registry.requests.count, 0);

		p->make(); // remembered
		OAK_ASSERT_EQ(p->controller.onlyInstalledCheckbox.state, NSControlStateValueOn);

		p->type(@"zig");
		[p->controller.onlyInstalledCheckbox performClick:nil];
		OAK_ASSERT(!p->controller.resultsViewController.view.hidden);
		OAK_ASSERT(p->controller.scrollView.hidden);
	});
	OAK_ASSERT(WaitUntil(^{ return (BOOL)(p->registry.requests.count == 1); }));
	OnMain(^{
		[p->controller.onlyInstalledCheckbox performClick:nil];
		OAK_ASSERT(p->registry.progresses[0].isCancelled);
		OAK_ASSERT(p->controller.resultsViewController.view.hidden);

		[p->controller.onlyInstalledCheckbox performClick:nil];
		p->type(@"");
		OAK_ASSERT(p->controller.resultsViewController.view.hidden);
		OAK_ASSERT(!p->controller.scrollView.hidden);
	});
	usleep(100000);
	OnMain(^{ OAK_ASSERT_EQ(p->registry.requests.count, 1); });
}

void test_results_mark_installed ()
{
	page_t page;
	page_t* p = &page;
	OnMain(^{
		fixture_t f;
		ListBundle(f.bundle("Python", "ms-python.python"), nil); // version 1.2
		ListBundle(f.bundle("Same", "test.same"), nil);
		ListBundle(f.bundle("Native"), @"Languages");
		p->type(@"python");
	});
	OAK_ASSERT(WaitUntil(^{ return (BOOL)(p->registry.requests.count == 1); }));
	OnMain(^{
		p->registry.replies[0](Page(@[ Available(@"ms-python", @"python", @"1.3", @"Python"), Available(@"other", @"python", @"1.2", @"Python"), Available(@"Test", @"Same", @"1.2"), Available(@"a", @"native", @"1", @"Native") ]), nil);
		std::string states;
		for(NSInteger row = 0; row < 4; ++row)
		{
			ExtensionResultCell* cell = p->cell(row);
			states += to_s([NSString stringWithFormat:@"%@:%@/%@ ", cell.nameLabel.stringValue, cell.installButton.hidden ? @"-" : cell.installButton.title, cell.stateLabel.stringValue]);
		}
		OAK_ASSERT_EQ(states, "Python:Update/1.2 installed Python:Install/ Same:-/Installed Native:Install/ ");
		OAK_ASSERT_EQ(to_s(p->cell(1).infoLabel.stringValue), "other.python · 1.2 · 0 downloads · publisher not verified");
		OAK_ASSERT_EQ(to_s(p->cell(1).installButton.accessibilityLabel), "Install Python, other.python");

		// Installed meanwhile
		fixture_t f;
		Bundle* bundle = ListBundle(f.bundle("Python", "other.python"), nil);
		OAK_ASSERT(p->cell(1).installButton.hidden);

		// Following a link to an installed one leaves the results
		[p->controller revealBundle:bundle];
		OAK_ASSERT(p->controller.resultsViewController.view.hidden);
		OAK_ASSERT([p->controller.selectedBundles isEqual:@[ bundle ]]);
	});
}

void test_downloading_from_results ()
{
	page_t page;
	page_t* p = &page;
	OnMain(^{ p->type(@"foo"); });
	OAK_ASSERT(WaitUntil(^{ return (BOOL)(p->registry.requests.count == 1); }));
	OnMain(^{
		p->registry.replies[0](Page(@[ Available(@"test", @"foo") ]), nil);
		[p->cell(0).installButton performClick:nil];
		OAK_ASSERT_EQ(p->registry.downloads.count, 1);
		OAK_ASSERT(p->cell(0).installButton.hidden && !p->cell(0).cancelButton.hidden && !p->cell(0).progressIndicator.hidden);
		p->registry.downloadReplies[0](RegistryError(VSCodeExtensionRegistryErrorDamaged, @"Damaged"));
		OAK_ASSERT_EQ(to_s(p->cell(0).installButton.title), "Try Again");
		OAK_ASSERT_EQ(to_s(p->cell(0).summaryLabel.stringValue), "Damaged");

		[p->cell(0).installButton performClick:nil];
		[p->cell(0).cancelButton performClick:nil];
		OAK_ASSERT(p->registry.downloads[1].isCancelled);
		p->registry.downloadReplies[1]([NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]);
		OAK_ASSERT_EQ(to_s(p->cell(0).installButton.title), "Install");
		for(NSURL* file in p->registry.files)
			OAK_ASSERT(![NSFileManager.defaultManager fileExistsAtPath:file.URLByDeletingLastPathComponent.path]);
	});
}

void test_messages ()
{
	page_t page;
	page_t* p = &page;
	OnMain(^{
		p->type(@"foo");
		OAK_ASSERT_EQ(to_s(p->controller.resultsViewController.messageView.title), "Searching Open VSX…");
	});
	OAK_ASSERT(WaitUntil(^{ return (BOOL)(p->registry.requests.count == 1); }));
	OnMain(^{
		ListMessageView* message = p->controller.resultsViewController.messageView;
		p->registry.replies[0](nil, RegistryError(VSCodeExtensionRegistryErrorOffline));
		OAK_ASSERT_EQ(to_s(message.title), "You Are Offline");
		OAK_ASSERT(!message.button.hidden);
		[message.button performClick:nil];
		OAK_ASSERT_EQ(to_s(message.title), "Searching Open VSX…");
	});
	OAK_ASSERT(WaitUntil(^{ return (BOOL)(p->registry.requests.count == 2); }));
	OnMain(^{
		ListMessageView* message = p->controller.resultsViewController.messageView;
		p->registry.replies[1](nil, RegistryError(VSCodeExtensionRegistryErrorRateLimited, @"Try again in 5 seconds."));
		OAK_ASSERT_EQ(to_s(message.title), "Open VSX Is Limiting Requests");
		OAK_ASSERT_EQ(to_s(message.detail), "Try again in 5 seconds.");
		[message.button performClick:nil];
	});
	OAK_ASSERT(WaitUntil(^{ return (BOOL)(p->registry.requests.count == 3); }));
	OnMain(^{
		ListMessageView* message = p->controller.resultsViewController.messageView;
		p->registry.replies[2](Page(@[ ]), nil);
		OAK_ASSERT_EQ(to_s(message.title), "No Extensions Match “foo”");
		OAK_ASSERT(message.button.hidden);
	});
}

void test_scrolling_loads_more ()
{
	page_t page;
	page_t* p = &page;
	OnMain(^{ p->type(@"foo"); });
	OAK_ASSERT(WaitUntil(^{ return (BOOL)(p->registry.requests.count == 1); }));
	OnMain(^{
		NSMutableArray* extensions = [NSMutableArray array];
		for(int i = 0; i < 30; ++i)
			[extensions addObject:Available(@"test", [NSString stringWithFormat:@"e%d", i])];
		p->registry.replies[0](Page(extensions, 30), nil);
		[p->controller.view layoutSubtreeIfNeeded];
	});
	usleep(50000);
	OnMain(^{
		OAK_ASSERT_EQ(p->registry.requests.count, 1);
		[p->controller.resultsViewController.tableView scrollRowToVisible:29];
	});
	OAK_ASSERT(WaitUntil(^{ return (BOOL)(p->registry.requests.count == 2); }));
	OnMain(^{
		OAK_ASSERT_EQ(to_s(p->registry.requests[1]), "foo@30");
		OAK_ASSERT_EQ(p->controller.resultsViewController.tableView.numberOfRows, 31);
		p->registry.replies[1](Page(@[ Available(@"test", @"last") ]), nil);
		OAK_ASSERT_EQ(p->controller.resultsViewController.tableView.numberOfRows, 31);
	});
}
