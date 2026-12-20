#import "DAPTypes.h"

static id ValueOfClass (NSDictionary* dictionary, NSString* key, Class type)
{
	id value = [dictionary isKindOfClass:NSDictionary.class] ? dictionary[key] : nil;
	return [value isKindOfClass:type] ? value : nil;
}

NSString* DAPString (NSDictionary* dictionary, NSString* key)         { return ValueOfClass(dictionary, key, NSString.class); }
NSNumber* DAPNumber (NSDictionary* dictionary, NSString* key)         { return ValueOfClass(dictionary, key, NSNumber.class); }
NSDictionary* DAPDictionary (NSDictionary* dictionary, NSString* key) { return ValueOfClass(dictionary, key, NSDictionary.class); }
BOOL DAPFlag (NSDictionary* dictionary, NSString* key)                { return DAPNumber(dictionary, key).boolValue; }

NSArray<NSDictionary*>* DAPDictionaries (NSDictionary* dictionary, NSString* key)
{
	NSMutableArray* res = [NSMutableArray array];
	for(id value in (NSArray*)ValueOfClass(dictionary, key, NSArray.class))
	{
		if([value isKindOfClass:NSDictionary.class])
			[res addObject:value];
	}
	return res;
}

static NSInteger Position (NSDictionary* dictionary, NSString* key)
{
	return MAX(0, DAPNumber(dictionary, key).integerValue);
}

@implementation DAPBreakpoint
- (instancetype)initWithRequestedLine:(NSInteger)line response:(NSDictionary*)response
{
	if(self = [super init])
	{
		_requestedLine = line;
		_line          = line;
		[self updateWithResponse:response];
	}
	return self;
}

- (void)updateWithResponse:(NSDictionary*)response
{
	_identifier = DAPNumber(response, @"id") ?: _identifier;
	_verified   = DAPFlag(response, @"verified");
	_message    = _verified ? nil : DAPString(response, @"message");
	_line       = Position(response, @"line") ?: _line;
}
@end

@implementation DAPThread
- (instancetype)initWithResponse:(NSDictionary*)response
{
	if(self = [super init])
	{
		_identifier = DAPNumber(response, @"id").integerValue;
		_name       = DAPString(response, @"name") ?: @"";
	}
	return self;
}
@end

@implementation DAPStackFrame
- (instancetype)initWithResponse:(NSDictionary*)response
{
	if(self = [super init])
	{
		_identifier = DAPNumber(response, @"id").integerValue;
		_name       = DAPString(response, @"name") ?: @"?";
		_line       = Position(response, @"line");
		_column     = Position(response, @"column");

		// With a reference the source is to be fetched from the adapter, whatever the path says.
		NSDictionary* source = DAPDictionary(response, @"source");
		NSString* path = DAPString(source, @"path");
		_path = DAPNumber(source, @"sourceReference").integerValue == 0 && path.isAbsolutePath ? path : nil;
	}
	return self;
}
@end

@implementation DAPVariable
- (instancetype)initWithResponse:(NSDictionary*)response
{
	if(self = [super init])
	{
		_name         = DAPString(response, @"name") ?: @"?";
		_value        = DAPString(response, @"value") ?: @"";
		_type         = DAPString(response, @"type");
		_reference    = MAX(0, DAPNumber(response, @"variablesReference").integerValue);
		_indexedCount = MAX(0, DAPNumber(response, @"indexedVariables").integerValue);
		_expensive    = DAPFlag(response, @"expensive");
	}
	return self;
}
@end
