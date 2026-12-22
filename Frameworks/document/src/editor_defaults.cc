#include "editor_defaults.h"
#include <bundles/bundles.h>
#include <plist/plist.h>

static int const kMaxTabSize = 32;

editor_defaults_t editor_defaults (std::string const& fileType)
{
	editor_defaults_t res;
	if(fileType == NULL_STR || fileType.empty())
		return res;

	plist::any_t const settings = bundles::value_for_setting("editorDefaults", fileType);
	int32_t tabSize;
	if(plist::get_key_path(settings, "tabSize", tabSize) && 1 <= tabSize && tabSize <= kMaxTabSize)
		res.tab_size = tabSize;
	plist::get_key_path(settings, "softTabs", res.soft_tabs);
	plist::get_key_path(settings, "softWrap", res.soft_wrap);
	return res;
}
