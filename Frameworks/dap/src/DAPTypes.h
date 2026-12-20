#ifndef DAP_TYPES_H_6HC4RW9P
#define DAP_TYPES_H_6HC4RW9P

#import <Foundation/Foundation.h>

// Values from an adapter’s message, or nil when missing or of another type.
NSString* DAPString (NSDictionary* dictionary, NSString* key);
NSNumber* DAPNumber (NSDictionary* dictionary, NSString* key);
NSDictionary* DAPDictionary (NSDictionary* dictionary, NSString* key);
NSArray<NSDictionary*>* DAPDictionaries (NSDictionary* dictionary, NSString* key); // without elements of other types, never nil
BOOL DAPFlag (NSDictionary* dictionary, NSString* key);

// Lines and columns start at 1 everywhere, and are 0 when unknown.

@interface DAPBreakpoint : NSObject
@property (nonatomic, readonly) NSInteger requestedLine;
@property (nonatomic, readonly) NSInteger line; // where the adapter placed it
@property (nonatomic, readonly) BOOL verified;
@property (nonatomic, readonly) NSString* message; // why it is not verified, or nil
@property (nonatomic, readonly) NSNumber* identifier;
- (instancetype)initWithRequestedLine:(NSInteger)line response:(NSDictionary*)response;
- (void)updateWithResponse:(NSDictionary*)response;
@end

@interface DAPThread : NSObject
@property (nonatomic, readonly) NSInteger identifier;
@property (nonatomic, readonly) NSString* name;
- (instancetype)initWithResponse:(NSDictionary*)response;
@end

@interface DAPStackFrame : NSObject
@property (nonatomic, readonly) NSInteger identifier;
@property (nonatomic, readonly) NSString* name;
@property (nonatomic, readonly) NSString* path; // nil when there is no source file
@property (nonatomic, readonly) NSInteger line;
@property (nonatomic, readonly) NSInteger column;
- (instancetype)initWithResponse:(NSDictionary*)response;
@end

// A variable, or a scope holding variables.
@interface DAPVariable : NSObject
@property (nonatomic, readonly) NSString* name;
@property (nonatomic, readonly) NSString* value; // empty for a scope
@property (nonatomic, readonly) NSString* type;  // or nil
@property (nonatomic, readonly) NSInteger reference; // to fetch its children with, 0 when it has none
@property (nonatomic, readonly) NSInteger indexedCount;
@property (nonatomic, readonly) BOOL expensive; // a scope that should only be fetched on request
- (instancetype)initWithResponse:(NSDictionary*)response;
@end

#endif /* end of include guard: DAP_TYPES_H_6HC4RW9P */
