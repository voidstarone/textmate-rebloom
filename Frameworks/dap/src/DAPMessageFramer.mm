#include "DAPMessageFramer.h"
#include <strings.h>

namespace
{
	// Header lines other than Content-Length are ignored, also ones that are no header:
	// some adapters print to stdout before their first message.
	bool parse_content_length (std::string const& header, size_t& length, bool& invalid)
	{
		static std::string const kName = "content-length:";

		bool found = false;
		for(size_t from = 0; from < header.size(); )
		{
			size_t to = std::min(header.find('\n', from), header.size());
			std::string line = header.substr(from, to - from);
			from = to + 1;

			if(strncasecmp(line.c_str(), kName.c_str(), kName.size()) != 0)
				continue;

			std::string value = line.substr(kName.size());
			size_t const first = value.find_first_not_of(" \t");
			size_t const last  = value.find_last_not_of(" \t\r");
			value = first == std::string::npos ? "" : value.substr(first, last - first + 1);

			if(value.empty() || value.size() > 12 || value.find_first_not_of("0123456789") != std::string::npos)
				return invalid = true, false;

			length = std::stoull(value);
			found  = true;
		}
		return found;
	}
}

namespace dap
{
	void framer_t::append (char const* bytes, size_t length)
	{
		if(_offset > 0 && (_offset == _buffer.size() || _offset > 1024 * 1024))
		{
			_buffer.erase(0, _offset);
			_offset = 0;
		}
		_buffer.append(bytes, length);
	}

	framer_t::result_t framer_t::fail (std::string const& message)
	{
		_error = message;
		_buffer.clear();
		_offset = 0;
		return result_t::error;
	}

	framer_t::result_t framer_t::next (std::string& body)
	{
		if(!_error.empty())
			return result_t::error;

		if(!_hasHeader)
		{
			static std::string const kSeparator = "\r\n\r\n";

			size_t const end = _buffer.find(kSeparator, _offset);
			if((end == std::string::npos ? _buffer.size() : end) - _offset > kMaximumHeaderSize)
				return fail("The header of a message is too long.");
			if(end == std::string::npos)
				return result_t::incomplete;

			bool invalid = false;
			if(!parse_content_length(_buffer.substr(_offset, end - _offset), _expected, invalid))
				return fail(invalid ? "A message has an invalid Content-Length header." : "A message has no Content-Length header.");
			if(_expected > kMaximumBodySize)
				return fail("A message is too long.");

			_offset    = end + kSeparator.size();
			_hasHeader = true;
		}

		if(_buffer.size() - _offset < _expected)
			return result_t::incomplete;

		body = _buffer.substr(_offset, _expected);
		_offset   += _expected;
		_hasHeader = false;
		return result_t::message;
	}

	std::string framer_t::frame (std::string const& body)
	{
		return "Content-Length: " + std::to_string(body.size()) + "\r\n\r\n" + body;
	}

} /* dap */
