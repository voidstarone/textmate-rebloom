// Does not write to the settings of the user
@interface TestUserDefaults : NSUserDefaults
@property (nonatomic) NSMutableDictionary* values;
@end

@implementation TestUserDefaults
- (id)objectForKey:(NSString*)key                 { return _values[key]; }
- (NSString*)stringForKey:(NSString*)key          { return _values[key]; }
- (void)setObject:(id)value forKey:(NSString*)key { _values = _values ?: [NSMutableDictionary dictionary]; _values[key] = value; }
- (void)removeObjectForKey:(NSString*)key         { [_values removeObjectForKey:key]; }
@end
