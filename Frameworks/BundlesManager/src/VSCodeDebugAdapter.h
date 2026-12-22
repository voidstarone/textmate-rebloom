NS_ASSUME_NONNULL_BEGIN

// The debug adapter of a VS Code extension, if it runs without the extension’s code. As for
// language servers, this is from a list of known extensions.
@interface VSCodeDebugAdapter : NSObject
@property (nonatomic, readonly) NSArray<NSString*>* types; // in launch.json

// Nil if the extension is not known to have one, or its folder is needed and not given.
+ (nullable instancetype)adapterForExtension:(NSString*)identifier folder:(nullable NSString*)folder;
// Whether the adapter is in the extension’s folder, i.e. unusable without one.
+ (BOOL)isAdapterBundledWithExtension:(NSString*)identifier;

// The program and its arguments, from the newest version next to the extension’s folder.
// Nil if a part of the extension that it needs is missing or can’t be used.
@property (nonatomic, readonly, nullable) NSArray<NSString*>* command;
@end

NS_ASSUME_NONNULL_END
