#ifndef DAP_MESSAGE_FRAMER_H_4WQ8ZN2K
#define DAP_MESSAGE_FRAMER_H_4WQ8ZN2K

#include <string>

namespace dap
{
	// Splits a byte stream into the bodies of messages framed with Content-Length headers.
	struct framer_t
	{
		enum class result_t { message, incomplete, error };

		static constexpr size_t kMaximumHeaderSize = 16 * 1024;
		static constexpr size_t kMaximumBodySize   = 64 * 1024 * 1024;

		void append (char const* bytes, size_t length);

		// Once the framing is lost it can’t be found again: all later calls return the same error.
		result_t next (std::string& body);
		std::string const& error () const { return _error; }

		static std::string frame (std::string const& body);

	private:
		result_t fail (std::string const& message);

		std::string _buffer;
		std::string _error;
		size_t _offset   = 0;     // of the first byte not consumed
		size_t _expected = 0;     // length of the body, when _hasHeader
		bool _hasHeader  = false;
	};

} /* dap */

#endif /* end of include guard: DAP_MESSAGE_FRAMER_H_4WQ8ZN2K */
