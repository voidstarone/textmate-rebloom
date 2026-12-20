#ifndef BUNDLES_LANGUAGES_H_T4WK8ZQD
#define BUNDLES_LANGUAGES_H_T4WK8ZQD

#include "item.h"

namespace bundles
{
	// What a bundle has for a language, besides its parser (the grammar).
	enum class part_t { injections, snippets, commands, settings };

	// What the user chose for a language. Anything not mentioned has its default.
	struct language_choice_t
	{
		std::optional<oak::uuid_t> parser;                        // the grammar, a nil UUID for none
		std::map<oak::uuid_t, std::map<part_t, bool>> parts;      // bundle → part → on

		bool empty () const                                     { return !parser && parts.empty(); }
		bool operator== (language_choice_t const& rhs) const    { return parser == rhs.parser && parts == rhs.parts; }
	};

	typedef std::map<std::string, language_choice_t> language_choices_t; // by language_t::identifier

	// The parsers that were in use for a language without being chosen, first those used
	// first. Another one arriving does not replace them, and a missing one resumes its
	// place when it returns, as when its bundle is updated.
	typedef std::map<std::string, std::vector<oak::uuid_t>> parsers_used_t;

	// For storing the choices. Reading ignores what it does not understand.
	language_choices_t language_choices_from_plist (plist::dictionary_t const& plist);
	plist::dictionary_t to_plist (language_choices_t const& choices);
	parsers_used_t parsers_used_from_plist (plist::dictionary_t const& plist);
	plist::dictionary_t to_plist (parsers_used_t const& parsers);

	struct language_t
	{
		std::string identifier;        // a scope, the same whichever of the parsers are installed
		std::string name;
		std::set<std::string> scopes;  // root scopes of the parsers, and other names for these
		std::vector<item_ptr> parsers; // includes those that are off
		item_ptr parser;               // the only one that is on, if any
	};

	struct language_plugin_t
	{
		item_ptr bundle;
		std::vector<item_ptr> parsers;
		std::map<part_t, std::vector<item_ptr>> parts;
	};

	// The root scope for a language, when there is more than one name in use for it.
	std::string canonical_language_scope (std::string const& scope);

	// Whether the item can be switched on and off. Otherwise it was disabled in the Bundle Editor.
	bool is_switchable (item_ptr const& item);

	// The languages in a set of bundle items, and which of the items are on for each.
	//
	// Grammars are for the same language when they have the same root scope, or other
	// names for the same (see canonical_language_scope), or declare it (kFieldLanguageScope).
	// When a bundle has several such scopes, it needs all of them: each is then a language.
	struct languages_t
	{
		languages_t (std::vector<item_ptr> const& items, language_choices_t const& choices, parsers_used_t const& parsersUsed = { });
		languages_t (languages_t const&) = delete;
		languages_t& operator= (languages_t const&) = delete;

		std::vector<language_t> const& all () const { return _languages; }

		language_t const* with_identifier (std::string const& identifier) const;
		language_t const* with_scope (std::string const& rootScope) const;
		// The innermost language, e.g. JavaScript for ‘text.html.basic source.js.embedded.html’.
		language_t const* at (scope::context_t const& scope) const;
		// Nil unless the item is the parser of a language, on or off.
		language_t const* of_parser (item_ptr const& item) const;

		// What to pass for the next index, so that the parsers now in use stay that.
		parsers_used_t parsers_used () const;

		std::vector<language_plugin_t> plugins (language_t const& language) const;

		// For scope::wildcard, whether it is on for any language.
		bool is_on (item_ptr const& item, scope::context_t const& scope) const;
		bool is_on (item_ptr const& item, language_t const& language) const;
		// Whether the item belongs with the parser the user chose, and goes before others that match as well.
		bool is_preferred (item_ptr const& item, scope::context_t const& scope) const;

	private:
		void setup_languages (std::vector<item_ptr> const& items);
		item_ptr parser_in_use (language_t const& language) const;
		language_choice_t const* choice (language_t const& language) const;
		std::vector<language_t const*> const& languages_for_selector (std::string const& selector, oak::uuid_t const& bundle) const;
		std::vector<language_t const*> languages_for_item (item_ptr const& item) const;

		std::vector<item_ptr> _items;
		language_choices_t _choices;
		parsers_used_t _parsers_used;
		std::vector<language_t> _languages;
		std::unordered_map<std::string, language_t const*> _by_scope;
		std::unordered_map<std::string, std::vector<language_t const*>> _by_prefix; // of a scope, e.g. ‘text.html’
		std::unordered_map<item_t const*, language_t const*> _by_parser;
		std::map<oak::uuid_t, std::vector<language_t const*>> _by_bundle;           // having the parser
		// Only for items that are not simply on
		std::unordered_map<item_t const*, std::vector<language_t const*>> _by_item;
		mutable std::map<std::string, std::vector<language_t const*>> _by_selector;
	};

	typedef std::shared_ptr<languages_t const> languages_ptr;

	// For the current index and choices. What query() returns follows these.
	languages_ptr languages ();
	language_choices_t const& language_choices ();
	// Calls the callbacks, as for a new index, unless nothing changed.
	void set_language_choices (language_choices_t const& choices);
	bool is_on (item_ptr const& item, scope::context_t const& scope);
	// For use from the next index on. Does not call the callbacks.
	void set_parsers_used (parsers_used_t const& parsers);

} /* bundles */

#endif /* end of include guard: BUNDLES_LANGUAGES_H_T4WK8ZQD */
