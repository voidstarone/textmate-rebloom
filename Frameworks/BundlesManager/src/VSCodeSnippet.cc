#include "VSCodeSnippet.h"
#include <oak/oak.h>
#include <cstring>
#include <map>

namespace
{
	// Variables whose value comes from a (fixed) shell command.
	static std::map<std::string, std::string> const& command_variables ()
	{
		static auto const res = new std::map<std::string, std::string>{
			{ "CLIPBOARD",                "pbpaste"                                                           },
			{ "CURRENT_YEAR",             "date +%Y"                                                          },
			{ "CURRENT_YEAR_SHORT",       "date +%y"                                                          },
			{ "CURRENT_MONTH",            "date +%m"                                                          },
			{ "CURRENT_MONTH_NAME",       "date +%B"                                                          },
			{ "CURRENT_MONTH_NAME_SHORT", "date +%b"                                                          },
			{ "CURRENT_DATE",             "date +%d"                                                          },
			{ "CURRENT_DAY_NAME",         "date +%A"                                                          },
			{ "CURRENT_DAY_NAME_SHORT",   "date +%a"                                                          },
			{ "CURRENT_HOUR",             "date +%H"                                                          },
			{ "CURRENT_MINUTE",           "date +%M"                                                          },
			{ "CURRENT_SECOND",           "date +%S"                                                          },
			{ "CURRENT_SECONDS_UNIX",     "date +%s"                                                          },
			{ "CURRENT_TIMEZONE_OFFSET",  "date +%z | sed 's/..$/:&/'"                                        },
			{ "RANDOM",                   "jot -r 1 100000 999999"                                            },
			{ "RANDOM_HEX",               "openssl rand -hex 3"                                               },
			{ "UUID",                     "uuidgen | tr A-F a-f"                                              },
			{ "RELATIVE_FILEPATH",        "printf %s \"${TM_FILEPATH#\"$TM_PROJECT_DIRECTORY\"/}\""           },
			{ "TM_LINE_INDEX",            "echo $((TM_LINE_NUMBER-1))"                                        }, // TextMate’s variable is the column
		};
		return *res;
	}

	// Variables that are TextMate’s own, under another name.
	static std::map<std::string, std::string> const& renamed_variables ()
	{
		static auto const res = new std::map<std::string, std::string>{
			{ "WORKSPACE_FOLDER",    "TM_PROJECT_DIRECTORY" },
			{ "LINE_COMMENT",        "TM_COMMENT_START"     },
			{ "BLOCK_COMMENT_START", "TM_COMMENT_START_2"   },
			{ "BLOCK_COMMENT_END",   "TM_COMMENT_END_2"     },
		};
		return *res;
	}

	struct converter_t
	{
		converter_t (std::string const& src, std::set<std::string>* derived) : _src(src), _derived(derived) { }

		std::string convert ()
		{
			std::string res;
			parse_body(res, false);
			return res;
		}

	private:
		static size_t const kMaxDepth = 64;

		std::string const& _src;
		std::set<std::string>* _derived;
		size_t _i     = 0;
		size_t _depth = 0;

		bool at (char ch) const { return _i < _src.size() && _src[_i] == ch; }

		static bool is_digit (char ch) { return '0' <= ch && ch <= '9'; }
		static bool is_name (char ch)  { return is_digit(ch) || ('a' <= ch && ch <= 'z') || ('A' <= ch && ch <= 'Z') || ch == '_'; }

		std::string read_while (bool(*pred)(char))
		{
			size_t const from = _i;
			while(_i < _src.size() && pred(_src[_i]))
				++_i;
			return _src.substr(from, _i - from);
		}

		// Text of a snippet or, when nested, of a placeholder’s default value.
		static void append_text (char ch, bool nested, std::string& dst)
		{
			if(ch == '\\' || ch == '$' || ch == '`' || (nested && ch == '}'))
				dst += '\\';
			dst += ch;
		}

		// Text of a format string or choice. Never a literal backtick: should TextMate
		// fail to parse what surrounds it, it would be read as the start of code.
		static void append_format (char ch, char stop, std::string& dst)
		{
			if(ch == '`')
			{
				dst += "\\x60";
				return;
			}

			if(ch == '\\' || ch == '$' || ch == '(' || ch == stop)
				dst += '\\';
			dst += ch;
		}

		// Returns false if nested and there is no closing brace.
		bool parse_body (std::string& dst, bool nested)
		{
			while(_i < _src.size())
			{
				char const ch = _src[_i];
				if(nested && ch == '}')
					return ++_i, true;

				if(ch == '\\' && _i+1 < _src.size() && strchr("\\$}", _src[_i+1]))
				{
					append_text(_src[_i+1], nested, dst);
					_i += 2;
				}
				else if(ch != '$' || !parse_dollar(dst))
				{
					append_text(ch, nested, dst);
					++_i;
				}
			}
			return !nested;
		}

		// Nothing is consumed or added when this returns false: the dollar sign is text.
		bool parse_dollar (std::string& dst)
		{
			size_t const backtrack = _i++;
			std::string tmp;
			if(_depth < kMaxDepth)
			{
				++_depth;
				bool const res = at('{') ? (++_i, parse_braces(tmp)) : parse_simple(tmp);
				--_depth;
				if(res)
					return dst += tmp, true;
			}
			return _i = backtrack, false;
		}

		bool parse_simple (std::string& dst)
		{
			if(_i == _src.size() || !is_name(_src[_i]))
				return false;
			if(is_digit(_src[_i])) // braces, so that text following it isn’t taken for a part of the number
				return dst = "${" + read_while(&is_digit) + "}", true;
			return dst = variable(read_while(&is_name), "}"), true;
		}

		bool parse_braces (std::string& dst)
		{
			if(_i == _src.size() || !is_name(_src[_i]))
				return false;

			bool const isTabStop = is_digit(_src[_i]);
			std::string const name = isTabStop ? read_while(&is_digit) : read_while(&is_name);
			if(_i == _src.size())
				return false;

			std::string suffix;
			switch(_src[_i++])
			{
				case '}':
					suffix = "}";
				break;

				case ':':
				{
					std::string content;
					if(!parse_body(content, true))
						return false;
					// After a colon TextMate reads +, ?, - and / as operators, for a variable.
					suffix = (isTabStop ? ":" : ":-") + content + "}";
				}
				break;

				case '|':
					if(!isTabStop || !parse_choices(suffix))
						return false;
				break;

				case '/':
					if(!parse_transform(suffix, isTabStop))
						return false;
				break;

				default:
					return false;
			}

			dst = isTabStop ? "${" + name + suffix : variable(name, suffix);
			return true;
		}

		bool parse_choices (std::string& dst)
		{
			dst = "|";
			while(_i < _src.size())
			{
				char ch = _src[_i++];
				if(ch == ',')
				{
					dst += ch;
					continue;
				}
				else if(ch == '|')
				{
					dst += "|}";
					return at('}') ? (++_i, true) : false;
				}

				if(ch == '\\' && _i < _src.size() && strchr("\\,|", _src[_i]))
					ch = _src[_i++];
				append_format(ch, ch == ',' ? ',' : '|', dst);
			}
			return false;
		}

		bool parse_transform (std::string& dst, bool isTabStop)
		{
			// Both ways TextMate reads the pattern drop one level of escaping from these.
			std::string pattern;
			for(; !at('/'); ++_i)
			{
				if(_i == _src.size())
					return false;

				if(_src[_i] == '\\' && _i+1 < _src.size())
				{
					char const next = _src[++_i];
					if(next == '/')
						pattern += "\\/";
					else if(next == '\\')
						pattern += "\\\\\\\\";
					else if(next == '`')
						pattern += "\\x60";
					else
						(pattern += '\\') += next;
				}
				else if(_src[_i] == '$' && _i+1 < _src.size() && _src[_i+1] == '{' && !isTabStop)
				{
					pattern += "[$]"; // would be read as a variable
				}
				else if(_src[_i] == '`')
				{
					pattern += "\\x60";
				}
				else
				{
					pattern += _src[_i];
				}
			}
			++_i;

			std::string format;
			if(!parse_format(format, '/'))
				return false;

			std::string options;
			for(; !at('}'); ++_i)
			{
				if(_i == _src.size() || !is_name(_src[_i]))
					return false;
				switch(_src[_i])
				{
					case 'g':
					case 'i': options += _src[_i]; break;
					case 's': options += 'm';      break; // dot matches newline
				}
			}
			++_i;

			dst = "/" + pattern + "/" + format + "/" + options + "}";
			return true;
		}

		bool parse_format (std::string& dst, char stop)
		{
			while(_i < _src.size())
			{
				char const ch = _src[_i++];
				if(ch == stop)
					return true;

				if(ch == '\\' && _i < _src.size())
				{
					char const next = _src[_i++];
					if(strchr("nrtULEul", next))
					{
						(dst += '\\') += next;
					}
					else
					{
						if(!strchr("\\$/}", next) && next != stop)
							append_format(ch, stop, dst);
						append_format(next, stop, dst);
					}
				}
				else if(ch == '$' && _i < _src.size() && is_digit(_src[_i]))
				{
					dst += "${" + read_while(&is_digit) + "}";
				}
				else if(ch == '$' && at('{'))
				{
					++_i;
					if(_depth >= kMaxDepth)
						return false;
					++_depth;
					bool const res = parse_capture(dst);
					--_depth;
					if(!res)
						return false;
				}
				else
				{
					append_format(ch, stop, dst);
				}
			}
			return false;
		}

		// A capture in a transform’s format, following its ‘${’.
		bool parse_capture (std::string& dst)
		{
			std::string const index = read_while(&is_digit);
			if(index.empty() || _i == _src.size())
				return false;

			dst += "${" + index;
			if(at('}'))
				return ++_i, dst += "}", true;
			if(!at(':'))
				return false;
			++_i;

			if(at('/'))
			{
				++_i;
				std::string const name = read_while(&is_name);
				if(!at('}'))
					return false;
				++_i;

				if(name == "upcase" || name == "downcase" || name == "capitalize")
					dst += ":/" + name;
				else if(name == "pascalcase")
					dst += ":/capitalize";
				return dst += "}", true;
			}

			if(at('?'))
			{
				++_i;
				std::string ifSet, ifNotSet;
				if(!parse_format(ifSet, ':') || !parse_format(ifNotSet, '}'))
					return false;
				return dst += ":?" + ifSet + ":" + ifNotSet + "}", true;
			}

			char const op = at('+') ? '+' : '-';
			if(at('+') || at('-'))
				++_i;
			std::string content;
			if(!parse_format(content, '}'))
				return false;
			return dst += std::string(":") + op + content + "}", true;
		}

		std::string variable (std::string const& name, std::string const& suffix)
		{
			auto const command = command_variables().find(name);
			if(command != command_variables().end())
				return "`" + command->second + "`"; // TextMate has no transforms for code

			auto const renamed = renamed_variables().find(name);
			if(renamed != renamed_variables().end())
				return "${" + renamed->second + suffix;

			if(_derived && vscode::derived_variable(name) != NULL_STR)
				_derived->insert(name);
			return "${" + name + suffix;
		}
	};
}

namespace vscode
{
	std::string convert_snippet (std::string const& body, std::set<std::string>* derivedVariables)
	{
		return converter_t(body, derivedVariables).convert();
	}

	std::string derived_variable (std::string const& name)
	{
		if(name == "TM_FILENAME_BASE")
			return "${TM_FILENAME/(.)\\.[^.]*$/$1/}";
		if(name == "WORKSPACE_NAME")
			return "${TM_PROJECT_DIRECTORY/^.*\\///}";
		return NULL_STR;
	}

} /* vscode */
