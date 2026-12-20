#ifndef ON_ENTER_H_7KQ2WZ4M
#define ON_ENTER_H_7KQ2WZ4M

#include <plist/plist.h>
#include <text/indent.h>

// Implements the ‘onEnterRules’ setting: What to insert for Return depending on
// the text around the caret, for example to continue a comment. The format and
// semantics are those of the same key in VS Code’s language configurations.

namespace on_enter
{
	struct context_t
	{
		std::string previous_line; // the line above the caret, empty if there is none
		std::string before;        // the caret’s line up to the caret
		std::string after;         // the rest of the line
	};

	struct insertion_t
	{
		std::string text;
		size_t after_caret = 0; // number of bytes at the end of ‘text’ which the caret should precede
	};

	// Returns std::nullopt when no rule matches, or when ‘rules’ isn’t an array of rules.
	std::optional<insertion_t> insertion_for_rules (plist::any_t const& rules, context_t const& context, text::indent_t const& indent);

} /* on_enter */

#endif /* end of include guard: ON_ENTER_H_7KQ2WZ4M */
