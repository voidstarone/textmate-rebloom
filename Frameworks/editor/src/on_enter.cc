#include "on_enter.h"
#include <regexp/indent.h>
#include <regexp/regexp.h>

namespace on_enter
{
	static std::string const kIndentNone          = "none";
	static std::string const kIndentIndent        = "indent";
	static std::string const kIndentIndentOutdent = "indentOutdent";
	static std::string const kIndentOutdent       = "outdent";

	struct action_t
	{
		std::string indent;
		std::string append_text;
		size_t remove_text = 0;
	};

	static std::optional<action_t> parse_action (plist::dictionary_t const& rule)
	{
		action_t res;
		if(!plist::get_key_path(rule, "action.indent", res.indent))
			return std::nullopt;
		if(res.indent != kIndentNone && res.indent != kIndentIndent && res.indent != kIndentIndentOutdent && res.indent != kIndentOutdent)
			return std::nullopt;

		plist::get_key_path(rule, "action.appendText", res.append_text);

		int32_t removeText;
		if(plist::get_key_path(rule, "action.removeText", removeText) && removeText > 0)
			res.remove_text = removeText;
		return res;
	}

	// A pattern that is missing puts no condition on the text, but one that is not valid never matches.
	static bool matches (plist::dictionary_t const& rule, std::string const& key, std::string const& text)
	{
		auto it = rule.find(key);
		if(it == rule.end())
			return true;
		std::string const* pattern = plist::get<std::string>(&it->second);
		return pattern && regexp::search(*pattern, text);
	}

	static std::string leading_whitespace (std::string const& str)
	{
		return str.substr(0, str.find_first_not_of(" \t"));
	}

	// A tab at the start of ‘appendText’ is one level of indent, regardless of the file’s tab size.
	static std::string with_indent (size_t column, std::string const& appendText, text::indent_t const& indent)
	{
		size_t const textStart = leading_whitespace(appendText).size();
		for(size_t i = 0; i < textStart; ++i)
			column += appendText[i] == '\t' ? indent.indent_size() - (column % indent.indent_size()) : 1;
		return indent::create(column, indent.tab_size(), indent.soft_tabs()) + appendText.substr(textStart);
	}

	static insertion_t perform (action_t const& action, std::string const& before, text::indent_t const& indent)
	{
		std::string whitespace = leading_whitespace(before);
		whitespace.resize(whitespace.size() - std::min(action.remove_text, whitespace.size()));
		size_t column = indent::leading_whitespace(whitespace.data(), whitespace.data() + whitespace.size(), indent.tab_size());

		if(action.indent == kIndentIndentOutdent)
		{
			std::string const lastLine = "\n" + with_indent(column, "", indent);
			return { "\n" + with_indent(column, action.append_text.empty() ? "\t" : action.append_text, indent) + lastLine, lastLine.size() };
		}

		std::string appendText = action.append_text;
		if(action.indent == kIndentIndent)
			appendText.insert(0, "\t");
		else if(action.indent == kIndentOutdent && column)
			column = (column - 1) - (column - 1) % indent.indent_size();
		return { "\n" + with_indent(column, appendText, indent) };
	}

	std::optional<insertion_t> insertion_for_rules (plist::any_t const& rules, context_t const& context, text::indent_t const& indent)
	{
		plist::array_t const* array = plist::get<plist::array_t>(&rules);
		if(!array)
			return std::nullopt;

		for(auto const& item : *array)
		{
			plist::dictionary_t const* rule = plist::get<plist::dictionary_t>(&item);
			if(!rule || rule->find("beforeText") == rule->end())
				continue;

			if(matches(*rule, "beforeText", context.before) && matches(*rule, "afterText", context.after) && matches(*rule, "previousLineText", context.previous_line))
			{
				if(auto const action = parse_action(*rule))
					return perform(*action, context.before, indent);
			}
		}
		return std::nullopt;
	}

} /* on_enter */
