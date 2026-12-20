#ifndef VSCODE_SNIPPET_H_Q7M2XK4D
#define VSCODE_SNIPPET_H_Q7M2XK4D

#include <set>
#include <string>

namespace vscode
{
	// Translate a VS Code snippet body to TextMate’s snippet syntax.
	//
	// The syntaxes are close, but TextMate runs `…` as shell code where VS Code
	// inserts it, so nothing from the source may reach the result as code.
	//
	// Names of variables that TextMate does not set itself are added to
	// ‘derivedVariables’, see derived_variable().
	std::string convert_snippet (std::string const& body, std::set<std::string>* derivedVariables = nullptr);

	// The format string giving a derived variable its value, for use in ‘shellVariables’.
	std::string derived_variable (std::string const& name);

} /* vscode */

#endif /* end of include guard: VSCODE_SNIPPET_H_Q7M2XK4D */
