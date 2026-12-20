#import <dap/DAPMessageFramer.h>

static std::vector<std::string> bodies (dap::framer_t& framer)
{
	std::vector<std::string> res;
	std::string body;
	while(framer.next(body) == dap::framer_t::result_t::message)
		res.push_back(body);
	return res;
}

static void append (dap::framer_t& framer, std::string const& str)
{
	framer.append(str.data(), str.size());
}

void test_framer_round_trip ()
{
	dap::framer_t framer;
	append(framer, dap::framer_t::frame("{}") + dap::framer_t::frame("") + dap::framer_t::frame("{\"a\":\"\r\n\r\n\"}"));
	OAK_ASSERT((bodies(framer) == std::vector<std::string>{ "{}", "", "{\"a\":\"\r\n\r\n\"}" }));
	OAK_ASSERT(framer.error().empty());
}

void test_framer_any_split ()
{
	std::string const stream = dap::framer_t::frame("first") + dap::framer_t::frame("second");
	for(size_t size = 1; size < stream.size(); ++size)
	{
		dap::framer_t framer;
		std::vector<std::string> res;
		for(size_t i = 0; i < stream.size(); i += size)
		{
			append(framer, stream.substr(i, size));
			for(auto const& body : bodies(framer))
				res.push_back(body);
		}
		OAK_ASSERT((res == std::vector<std::string>{ "first", "second" }));
	}
}

void test_framer_other_headers ()
{
	dap::framer_t framer;
	append(framer, "Welcome\nContent-Type: x\r\ncontent-length:  2 \r\n\r\nok");
	OAK_ASSERT((bodies(framer) == std::vector<std::string>{ "ok" }));
}

void test_framer_errors ()
{
	std::string const tooLong = "X: " + std::string(dap::framer_t::kMaximumHeaderSize, 'x');
	std::string const inputs[] = {
		"hello\r\n\r\n", "\r\n\r\n", "Content-Length: -1\r\n\r\n", "Content-Length: \r\n\r\n", "Content-Length: 2x\r\n\r\n",
		"Content-Length: 99999999999999999999999\r\n\r\n", "Content-Length: 99999999999\r\n\r\n", tooLong,
	};
	for(auto const& input : inputs)
	{
		dap::framer_t framer;
		append(framer, input);
		std::string body;
		OAK_ASSERT(framer.next(body) == dap::framer_t::result_t::error);
		OAK_ASSERT(!framer.error().empty());

		append(framer, dap::framer_t::frame("ok"));
		OAK_ASSERT(framer.next(body) == dap::framer_t::result_t::error);
	}
}
