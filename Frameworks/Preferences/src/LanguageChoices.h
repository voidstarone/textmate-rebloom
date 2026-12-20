#import <Foundation/Foundation.h>
#import <bundles/bundles.h>

// Posted on the main thread when the choices or the installed bundles changed.
extern NSString* const LanguageChoicesDidChangeNotification;

// Stores what the user chose for each language (see bundles::languages_t) in the
// user defaults, and has the bundle index follow it. Nothing is written to bundles.
@interface LanguageChoices : NSObject
@property (class, readonly) LanguageChoices* sharedInstance;

// Applies what is stored, and from then on records which parsers are in use: one
// that arrives later, also while not running, does not take over. To be called before the bundle index is first loaded.
- (void)activate;

// The language’s only parser, nil for none.
- (void)setParser:(bundles::item_ptr const&)parser forLanguage:(std::string const&)identifier;
// Switches several parts of a bundle at once.
- (void)setParts:(std::set<bundles::part_t> const&)parts ofBundle:(bundles::item_ptr const&)bundle on:(BOOL)flag forLanguage:(std::string const&)identifier;
@end
