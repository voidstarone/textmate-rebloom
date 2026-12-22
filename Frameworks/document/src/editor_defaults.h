#ifndef EDITOR_DEFAULTS_H_4KX7QW2N
#define EDITOR_DEFAULTS_H_4KX7QW2N

#include <string>

// What a document uses when no .tm_properties file has the setting.
struct editor_defaults_t
{
	int tab_size   = 4;
	bool soft_tabs = false;
	bool soft_wrap = false;
};

// Those of the file type, from the bundle setting ‘editorDefaults’: a dictionary with any
// of tabSize, softTabs and softWrap. It is one setting so that the user’s choices, which
// are stored in .tm_properties, always have priority.
editor_defaults_t editor_defaults (std::string const& fileType);

#endif /* end of include guard: EDITOR_DEFAULTS_H_4KX7QW2N */
