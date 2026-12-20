#include "languages.h"
#include <oak/debug.h>

namespace bundles
{
	static std::vector<std::pair<part_t, std::string>> const& part_names ()
	{
		static auto const* res = new std::vector<std::pair<part_t, std::string>>{
			{ part_t::injections, "injections" },
			{ part_t::snippets,   "snippets"   },
			{ part_t::commands,   "commands"   },
			{ part_t::settings,   "settings"   },
		};
		return *res;
	}

	static std::string const kChoiceParser = "parser";
	static std::string const kChoiceParts  = "parts";

	language_choices_t language_choices_from_plist (plist::dictionary_t const& plist)
	{
		language_choices_t res;
		for(auto const& [identifier, value] : plist)
		{
			plist::dictionary_t const* dict = plist::get<plist::dictionary_t>(&value);
			if(!dict)
				continue;

			language_choice_t choice;
			std::string parser;
			if(plist::get_key_path(*dict, kChoiceParser, parser))
			{
				if(parser.empty())
					choice.parser = oak::uuid_t();
				else if(oak::uuid_t::is_valid(parser))
					choice.parser = oak::uuid_t(parser);
			}

			auto const parts = dict->find(kChoiceParts);
			plist::dictionary_t const* bundles = parts == dict->end() ? nullptr : plist::get<plist::dictionary_t>(&parts->second);
			for(auto const& [bundle, states] : bundles ? *bundles : plist::dictionary_t())
			{
				if(!oak::uuid_t::is_valid(bundle) || !plist::get<plist::dictionary_t>(&states))
					continue;
				for(auto const& [part, name] : part_names())
				{
					bool flag;
					if(plist::get_key_path(states, name, flag))
						choice.parts[oak::uuid_t(bundle)][part] = flag;
				}
			}

			if(!choice.empty())
				res.emplace(identifier, choice);
		}
		return res;
	}

	plist::dictionary_t to_plist (language_choices_t const& choices)
	{
		plist::dictionary_t res;
		for(auto const& [identifier, choice] : choices)
		{
			if(choice.empty())
				continue;

			plist::dictionary_t dict, bundles;
			if(choice.parser)
				dict.emplace(kChoiceParser, *choice.parser ? to_s(*choice.parser) : std::string());
			for(auto const& [bundle, states] : choice.parts)
			{
				plist::dictionary_t parts;
				for(auto const& [part, name] : part_names())
				{
					auto state = states.find(part);
					if(state != states.end())
						parts.emplace(name, state->second);
				}
				if(!parts.empty())
					bundles.emplace(to_s(bundle), parts);
			}
			if(!bundles.empty())
				dict.emplace(kChoiceParts, bundles);
			res.emplace(identifier, dict);
		}
		return res;
	}

	parsers_used_t parsers_used_from_plist (plist::dictionary_t const& plist)
	{
		parsers_used_t res;
		for(auto const& [identifier, value] : plist)
		{
			plist::array_t const* array = plist::get<plist::array_t>(&value);
			for(auto const& any : array ? *array : plist::array_t())
			{
				std::string const* uuid = plist::get<std::string>(&any);
				if(uuid && oak::uuid_t::is_valid(*uuid))
					res[identifier].push_back(*uuid);
			}
		}
		return res;
	}

	plist::dictionary_t to_plist (parsers_used_t const& parsers)
	{
		plist::dictionary_t res;
		for(auto const& [identifier, uuids] : parsers)
		{
			plist::array_t array;
			for(auto const& uuid : uuids)
				array.push_back(to_s(uuid));
			res.emplace(identifier, array);
		}
		return res;
	}

	// ==========
	// = Scopes =
	// ==========

	// Only different names for one language. Dialects and templates are languages of their own.
	static std::vector<std::vector<std::string>> const& scope_names ()
	{
		static auto const* res = new std::vector<std::vector<std::string>>{
			{ "source.batchfile", "source.dosbatch" },
			{ "source.c++", "source.cpp" },
			{ "source.cs", "source.csharp" },
			{ "source.css.less", "source.less" },
			{ "source.css.scss", "source.scss" },
			{ "source.js.jsx", "source.jsx" },
			{ "source.makefile", "source.make" },
			{ "source.objc++", "source.objcpp" },
			{ "source.svelte", "text.html.svelte" },
			{ "source.terraform", "source.hcl.terraform" },
			{ "source.ts", "source.typescript" },
			{ "source.tsx", "source.ts.tsx" },
			{ "text.html.markdown", "text.markdown" },
			{ "text.html.vue", "source.vue" },
		};
		return *res;
	}

	std::string canonical_language_scope (std::string const& scope)
	{
		for(auto const& names : scope_names())
		{
			if(std::find(names.begin(), names.end(), scope) != names.end())
				return names.front();
		}
		return scope;
	}

	static bool is_root_scope (std::string const& atom)
	{
		return atom.starts_with("source.") || atom.starts_with("text.");
	}

	// The source.* and text.* scopes a selector has, other than those it excludes
	static std::set<std::string> root_scopes_in_selector (std::string const& selector)
	{
		static std::string const kSeparators = " \t\n,|&()^$:";

		std::set<std::string> res;
		for(size_t i = 0; i < selector.size(); )
		{
			if(selector[i] == '-')
			{
				// Excludes a group, or everything up to the next operator
				i = selector.find_first_not_of(" \t\n", i + 1);
				size_t depth = 0;
				for(; i < selector.size(); ++i)
				{
					char const ch = selector[i];
					if(ch == '(')
						++depth;
					else if(ch == ')' && depth)
						--depth;
					else if(!depth && (strchr(",|&)", ch) || (ch == '-' && strchr(" \t\n", selector[i-1]))))
						break;
				}
				continue;
			}

			size_t const end = std::min(selector.find_first_of(kSeparators, i), selector.size());
			if(end == i)
			{
				++i;
				continue;
			}

			std::string const atom = selector.substr(i, end - i);
			if(is_root_scope(atom) && atom.find('*') == std::string::npos)
				res.insert(atom);
			i = end;
		}
		return res;
	}

	// ===============
	// = languages_t =
	// ===============

	static bool is_deleted (item_ptr const& item)
	{
		return item->deleted() || item->bundle() && item->bundle()->deleted();
	}

	bool is_switchable (item_ptr const& item)
	{
		return !(item->disabled() && !item->off_by_default()) && !(item->bundle() && item->bundle()->disabled());
	}

	// Only to be used when nothing else is there
	static bool is_fallback (item_ptr const& item)
	{
		return item->disabled() && item->off_by_default();
	}

	static bool is_injection (item_ptr const& item)
	{
		return item->kind() == kItemTypeGrammar && item->value_for_field(kFieldGrammarInjectionSelector) != NULL_STR;
	}

	static bool is_parser (item_ptr const& item)
	{
		return item->kind() == kItemTypeGrammar && !is_injection(item) && item->value_for_field(kFieldGrammarScope) != NULL_STR;
	}

	static std::optional<part_t> part_for_item (item_ptr const& item)
	{
		switch(item->kind())
		{
			case kItemTypeGrammar:     return is_injection(item) ? std::optional<part_t>(part_t::injections) : std::nullopt;
			case kItemTypeSnippet:     return part_t::snippets;
			case kItemTypeCommand:
			case kItemTypeDragCommand:
			case kItemTypeMacro:       return part_t::commands;
			// Hidden ones serve other items, such as variables for snippets
			case kItemTypeSettings:    return item->hidden_from_user() ? std::nullopt : std::optional<part_t>(part_t::settings);
			default:                   return std::nullopt;
		}
	}

	languages_t::languages_t (std::vector<item_ptr> const& items, language_choices_t const& choices, parsers_used_t const& parsersUsed) : _items(items), _choices(choices), _parsers_used(parsersUsed)
	{
		setup_languages(items);

		std::set<oak::uuid_t> bundles;
		for(auto const& pair : _choices)
		{
			for(auto const& part : pair.second.parts)
				bundles.insert(part.first);
		}

		for(auto const& item : items)
		{
			if(part_for_item(item) && (is_fallback(item) || bundles.find(item->bundle_uuid()) != bundles.end()))
				_by_item.emplace(item.get(), languages_for_item(item));
		}
	}

	void languages_t::setup_languages (std::vector<item_ptr> const& items)
	{
		struct parser_t { item_ptr item; std::string scope, identifier; };
		std::vector<parser_t> parsers;
		std::map<std::pair<oak::uuid_t, std::string>, std::set<std::string>> scopesInBundle; // (bundle, identifier) → scopes
		for(auto const& item : items)
		{
			if(is_deleted(item) || !is_parser(item))
				continue;

			std::string const scope    = item->value_for_field(kFieldGrammarScope);
			std::string const declared = item->value_for_field(kFieldLanguageScope);
			std::string const identifier = canonical_language_scope(declared != NULL_STR ? declared : scope);
			parsers.push_back({ item, scope, identifier });
			scopesInBundle[{ item->bundle_uuid(), identifier }].insert(scope);
		}

		// A bundle having several scopes for a language needs all of them
		std::set<std::string> separate;
		for(auto const& [key, scopes] : scopesInBundle)
		{
			if(scopes.size() > 1)
				separate.insert(key.second);
		}

		std::map<std::string, size_t> indexes;
		for(auto const& parser : parsers)
		{
			std::string const& identifier = separate.find(parser.identifier) != separate.end() ? parser.scope : parser.identifier;
			auto [it, isNew] = indexes.emplace(identifier, _languages.size());
			if(isNew)
			{
				_languages.emplace_back();
				_languages.back().identifier = identifier;
				_languages.back().scopes.insert(identifier);
			}
			language_t& language = _languages[it->second];
			language.scopes.insert(parser.scope);
			language.parsers.push_back(parser.item);
		}

		// No pointers before this, as the vector was growing
		for(auto& language : _languages)
		{
			auto named = std::find_if(language.parsers.begin(), language.parsers.end(), [](item_ptr const& item){ return !item->disabled(); });
			language.name   = (named != language.parsers.end() ? *named : language.parsers.front())->name();
			language.parser = parser_in_use(language);

			for(auto const& parser : language.parsers)
			{
				_by_parser.emplace(parser.get(), &language);
				auto& inBundle = _by_bundle[parser->bundle_uuid()];
				if(std::find(inBundle.begin(), inBundle.end(), &language) == inBundle.end())
					inBundle.push_back(&language);
			}
			for(auto const& parser : language.parsers)
				_by_scope[parser->value_for_field(kFieldGrammarScope)] = &language;
		}

		// Other names, unless a grammar has it
		for(auto& language : _languages)
		{
			_by_scope.emplace(language.identifier, &language);
			if(separate.find(canonical_language_scope(language.identifier)) != separate.end())
				continue;
			for(auto const& names : scope_names())
			{
				if(names.front() != language.identifier)
					continue;
				for(auto const& name : names)
				{
					if(_by_scope.emplace(name, &language).second)
						language.scopes.insert(name);
				}
			}
		}

		for(auto const& language : _languages)
		{
			std::set<std::string> prefixes;
			for(auto const& scope : language.scopes)
			{
				for(size_t i = scope.find('.'); i != std::string::npos; )
				{
					i = scope.find('.', i + 1);
					prefixes.insert(scope.substr(0, i));
				}
			}
			for(auto const& prefix : prefixes)
				_by_prefix[prefix].push_back(&language);
		}
	}

	item_ptr languages_t::parser_in_use (language_t const& language) const
	{
		if(language_choice_t const* chosen = choice(language))
		{
			if(chosen->parser && !*chosen->parser)
				return item_ptr();
			for(auto const& parser : language.parsers)
			{
				if(chosen->parser && parser->uuid() == *chosen->parser && is_switchable(parser))
					return parser;
			}
		}

		auto used = _parsers_used.find(language.identifier);
		for(auto const& uuid : used != _parsers_used.end() ? used->second : std::vector<oak::uuid_t>())
		{
			for(auto const& parser : language.parsers)
			{
				if(parser->uuid() == uuid && is_switchable(parser))
					return parser;
			}
		}

		// Of several that are enabled the last one, as query() does for other items
		item_ptr res, fallback;
		for(auto const& parser : language.parsers)
		{
			if(!is_switchable(parser))
				continue;
			if(!is_fallback(parser))
				res = parser;
			else if(!fallback)
				fallback = parser;
		}
		return res ?: fallback;
	}

	language_choice_t const* languages_t::choice (language_t const& language) const
	{
		auto it = _choices.find(language.identifier);
		return it != _choices.end() ? &it->second : nullptr;
	}

	language_t const* languages_t::with_identifier (std::string const& identifier) const
	{
		auto it = std::find_if(_languages.begin(), _languages.end(), [&](language_t const& language){ return language.identifier == identifier; });
		return it != _languages.end() ? &*it : nullptr;
	}

	language_t const* languages_t::with_scope (std::string const& rootScope) const
	{
		auto it = _by_scope.find(rootScope);
		return it != _by_scope.end() ? it->second : nullptr;
	}

	language_t const* languages_t::of_parser (item_ptr const& item) const
	{
		auto it = _by_parser.find(item.get());
		return it != _by_parser.end() ? it->second : nullptr;
	}

	language_t const* languages_t::at (scope::context_t const& context) const
	{
		for(auto scope : { context.right, context.left })
		{
			for(; !scope.empty(); scope.pop_scope())
			{
				std::string atom = scope.back();
				if(!is_root_scope(atom))
					continue;

				// The language with most of the scope, e.g. ‘source.js’ for ‘source.js.embedded.html’
				while(true)
				{
					if(language_t const* language = with_scope(atom))
						return language;
					size_t const dot = atom.rfind('.');
					if(dot == std::string::npos)
						break;
					atom.resize(dot);
				}
			}
		}
		return nullptr;
	}

	std::vector<language_t const*> const& languages_t::languages_for_selector (std::string const& selector, oak::uuid_t const& bundle) const
	{
		// The bundle matters only for scopes of no language
		std::string const key = to_s(bundle) + selector;
		auto cached = _by_selector.find(key);
		if(cached != _by_selector.end())
			return cached->second;

		std::vector<language_t const*> res;
		auto add = [&](language_t const* language){
			if(std::find(res.begin(), res.end(), language) == res.end())
				res.push_back(language);
		};

		for(std::string atom : root_scopes_in_selector(selector))
		{
			// ‘text.html’ is for all languages whose scope starts with it
			auto inherits = _by_prefix.find(atom);
			if(inherits != _by_prefix.end())
			{
				for(auto const& language : inherits->second)
					add(language);
				continue;
			}

			language_t const* language = at(scope::scope_t(atom));
			if(language)
			{
				add(language);
				continue;
			}

			// A scope used inside the bundle’s languages, e.g. ‘source.php’ in ‘text.html.php’
			auto inBundle = _by_bundle.find(bundle);
			if(inBundle != _by_bundle.end())
			{
				for(auto const& own : inBundle->second)
					add(own);
			}
		}
		return _by_selector.emplace(key, res).first->second;
	}

	std::vector<language_t const*> languages_t::languages_for_item (item_ptr const& item) const
	{
		std::string const selector = is_injection(item) ? item->value_for_field(kFieldGrammarInjectionSelector) : to_s(item->scope_selector());
		return languages_for_selector(selector, item->bundle_uuid());
	}

	parsers_used_t languages_t::parsers_used () const
	{
		parsers_used_t res = _parsers_used;
		for(auto const& language : _languages)
		{
			language_choice_t const* chosen = choice(language);
			if(!language.parser || chosen && chosen->parser == language.parser->uuid())
				continue;
			auto& used = res[language.identifier];
			if(std::find(used.begin(), used.end(), language.parser->uuid()) == used.end())
				used.push_back(language.parser->uuid());
		}
		return res;
	}

	std::vector<language_plugin_t> languages_t::plugins (language_t const& language) const
	{
		std::vector<language_plugin_t> res;
		auto plugin = [&](item_ptr const& item) -> language_plugin_t& {
			auto it = std::find_if(res.begin(), res.end(), [&](language_plugin_t const& plugin){ return plugin.bundle == item->bundle(); });
			return it != res.end() ? *it : res.emplace_back(language_plugin_t{ item->bundle() });
		};

		for(auto const& parser : language.parsers)
		{
			if(parser->bundle())
				plugin(parser).parsers.push_back(parser);
		}

		for(auto const& item : _items)
		{
			std::optional<part_t> const part = part_for_item(item);
			if(!part || !item->bundle() || is_deleted(item))
				continue;
			auto const languages = languages_for_item(item);
			if(std::find(languages.begin(), languages.end(), &language) != languages.end())
				plugin(item).parts[*part].push_back(item);
		}
		return res;
	}

	bool languages_t::is_on (item_ptr const& item, language_t const& language) const
	{
		if(!is_switchable(item))
			return false;
		if(is_parser(item))
			return language.parser == item;

		auto const part = part_for_item(item);
		if(!part)
			return !item->disabled();

		if(language_choice_t const* chosen = choice(language))
		{
			auto bundle = chosen->parts.find(item->bundle_uuid());
			if(bundle != chosen->parts.end())
			{
				auto state = bundle->second.find(*part);
				if(state != bundle->second.end())
					return state->second;
			}
		}
		// What is off by default comes with the parser of the same bundle
		return !is_fallback(item) || language.parser && language.parser->bundle() == item->bundle();
	}

	bool languages_t::is_on (item_ptr const& item, scope::context_t const& scope) const
	{
		if(!is_switchable(item))
			return false;
		if(language_t const* language = of_parser(item))
			return language->parser == item;

		auto it = _by_item.find(item.get());
		if(it == _by_item.end())
			return !item->disabled();

		auto const& languages = it->second;
		if(scope == scope::wildcard)
			return languages.empty() ? !item->disabled() : std::any_of(languages.begin(), languages.end(), [&](language_t const* language){ return is_on(item, *language); });

		language_t const* language = at(scope);
		return std::find(languages.begin(), languages.end(), language) != languages.end() ? is_on(item, *language) : !item->disabled();
	}

	bool languages_t::is_preferred (item_ptr const& item, scope::context_t const& scope) const
	{
		if(_choices.empty() || scope == scope::wildcard)
			return false;
		language_t const* language     = at(scope);
		language_choice_t const* chosen = language ? choice(*language) : nullptr;
		return chosen && chosen->parser && language->parser && language->parser->uuid() == *chosen->parser && language->parser->bundle() == item->bundle();
	}

} /* bundles */
