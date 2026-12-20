#include "encoding.h"
#include "classifier.h"

namespace encoding
{
	std::vector<std::string> classifier_t::charsets () const
	{
		std::vector<std::string> res;
		for(auto const& pair : _charsets)
			res.emplace_back(pair.first);
		return res;
	}

	// =================
	// = Serialization =
	// =================

	// A flat list of length-prefixed words. These can number in the hundreds of
	// thousands, and as keys in an NSDictionary they collide so badly that both
	// saving and loading would take minutes.
	//
	//   file:    magic, count, charset…
	//   charset: name, count, (word, frequency)…, count, (byte, frequency)…
	//
	// Strings are a size followed by that many bytes. All integers are 64 bit little-endian.

	static char const kMagic[8] = { 'T', 'M', 'F', 'R', 'E', 'Q', '\0', '\2' };

	struct writer_t
	{
		void number (uint64_t value)
		{
			value = CFSwapInt64HostToLittle(value);
			data.append((char const*)&value, sizeof(value));
		}

		void string (std::string const& str)
		{
			number(str.size());
			data.append(str);
		}

		std::string data;
	};

	struct reader_t
	{
		reader_t (char const* first, char const* last) : _first(first), _last(last) { }

		std::string bytes (uint64_t size)
		{
			if(size > size_t(_last - _first))
				throw std::runtime_error("unexpected end of file");
			std::string res(_first, _first + size);
			_first += size;
			return res;
		}

		uint64_t number ()
		{
			uint64_t value;
			memcpy(&value, bytes(sizeof(value)).data(), sizeof(value));
			return CFSwapInt64LittleToHost(value);
		}

		std::string string () { return bytes(number()); }
		bool at_end () const  { return _first == _last; }

	private:
		char const* _first;
		char const* _last;
	};

	void classifier_t::set_charsets (std::map<std::string, record_t>&& charsets)
	{
		_charsets = std::move(charsets);
		_combined = record_t();

		for(auto& pair : _charsets)
		{
			pair.second.total_words = pair.second.total_bytes = 0;
			for(auto const& word : pair.second.words)
			{
				_combined.words[word.first] += word.second;
				_combined.total_words += word.second;
				pair.second.total_words += word.second;
			}
			for(auto const& byte : pair.second.bytes)
			{
				_combined.bytes[byte.first] += byte.second;
				_combined.total_bytes += byte.second;
				pair.second.total_bytes += byte.second;
			}
		}
	}

	void classifier_t::load (std::string const& path)
	{
		NSData* data = [NSData dataWithContentsOfFile:@(path.c_str())];
		if(!data)
			return;

		try {
			reader_t reader((char const*)data.bytes, (char const*)data.bytes + data.length);
			if(reader.bytes(sizeof(kMagic)) != std::string(kMagic, sizeof(kMagic)))
				throw std::runtime_error("unknown format");

			std::map<std::string, record_t> charsets;
			for(uint64_t i = reader.number(); i; --i)
			{
				record_t& r = charsets[reader.string()];
				for(uint64_t j = reader.number(); j; --j)
				{
					std::string const word = reader.string();
					r.words.emplace_hint(r.words.end(), word, reader.number());
				}
				for(uint64_t j = reader.number(); j; --j)
				{
					char const byte = reader.bytes(1)[0];
					r.bytes.emplace_hint(r.bytes.end(), byte, reader.number());
				}
			}

			if(!reader.at_end())
				throw std::runtime_error("trailing data");

			set_charsets(std::move(charsets));
		}
		catch(std::exception const& e) {
			os_log_error(OS_LOG_DEFAULT, "Failed to load ‘%{public}s’: %{public}s", path.c_str(), e.what());
		}
	}

	void classifier_t::load_legacy (std::string const& path)
	{
		// Reading this format has the same problem as writing it, so give up on a large file.
		static NSUInteger const kMaxLegacySize = 1024*1024;

		NSString* file = @(path.c_str());
		NSDictionary* attributes = [NSFileManager.defaultManager attributesOfItemAtPath:file error:nil];
		if(!attributes)
			return;
		if(attributes.fileSize > kMaxLegacySize)
		{
			os_log_info(OS_LOG_DEFAULT, "Skip ‘%{public}s’: too large (%llu bytes)", path.c_str(), attributes.fileSize);
			return;
		}

		NSData* data = [NSData dataWithContentsOfFile:file];
		if(!data)
			return;

		NSError* error = nil;
		NSSet* classes = [NSSet setWithObjects:NSDictionary.class, NSString.class, NSData.class, NSNumber.class, nil];
		NSDictionary* root = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:data error:&error];
		if(!root)
		{
			os_log_error(OS_LOG_DEFAULT, "Failed to load ‘%{public}s’: %{public}@", path.c_str(), error);
			return;
		}
		if([root[@"version"] unsignedIntegerValue] != 1)
			return;

		std::map<std::string, record_t> res;
		NSDictionary* charsets = root[@"charsets"];
		for(NSString* charset in charsets)
		{
			NSDictionary* rec = charsets[charset];
			record_t& r = res[charset.UTF8String];
			NSDictionary* words = rec[@"words"];
			for(id word in words) // NSData, or NSString as saved by even earlier versions
			{
				if([word isKindOfClass:NSData.class])
					r.words.emplace(std::string((char const*)[word bytes], [word length]), [words[word] unsignedLongLongValue]);
				else if([word isKindOfClass:NSString.class])
					r.words.emplace([word UTF8String], [words[word] unsignedLongLongValue]);
			}
			NSDictionary* bytes = rec[@"bytes"];
			for(NSNumber* byte in bytes)
				r.bytes.emplace(byte.unsignedCharValue, [bytes[byte] unsignedLongLongValue]);
		}
		set_charsets(std::move(res));
	}

	void classifier_t::save (std::string const& path) const
	{
		writer_t writer;
		writer.data.append(kMagic, sizeof(kMagic));
		writer.number(_charsets.size());
		for(auto const& pair : _charsets)
		{
			writer.string(pair.first);

			writer.number(pair.second.words.size());
			for(auto const& word : pair.second.words)
			{
				writer.string(word.first);
				writer.number(word.second);
			}

			writer.number(pair.second.bytes.size());
			for(auto const& byte : pair.second.bytes)
			{
				writer.data.append(1, byte.first);
				writer.number(byte.second);
			}
		}

		NSError* error = nil;
		NSData* data = [NSData dataWithBytesNoCopy:writer.data.data() length:writer.data.size() freeWhenDone:NO];
		if(![data writeToFile:@(path.c_str()) options:NSDataWritingAtomic error:&error])
			os_log_error(OS_LOG_DEFAULT, "Failed to save ‘%{public}s’: %{public}@", path.c_str(), error);
	}

} /* encoding */

@interface EncodingClassifier : NSObject
{
	NSString* _path;
	encoding::classifier_t _database;
	std::mutex _databaseMutex;

	BOOL _needsSaveDatabase;
	NSTimer* _saveDatabaseTimer;
}
@end

@implementation EncodingClassifier
+ (instancetype)sharedInstance
{
	static EncodingClassifier* sharedInstance = [self new];
	return sharedInstance;
}

- (instancetype)init
{
	if(self = [super init])
	{
		// Not the name used for the previous format, since other builds of TextMate share this folder.
		NSString* folder = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"com.macromates.TextMate"];
		_path = [folder stringByAppendingPathComponent:@"EncodingFrequencies.data"];
		if([NSFileManager.defaultManager fileExistsAtPath:_path])
				_database.load(_path.fileSystemRepresentation);
		else	_database.load_legacy([folder stringByAppendingPathComponent:@"EncodingFrequencies.plist"].fileSystemRepresentation);

		[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(applicationWillTerminate:) name:NSApplicationWillTerminateNotification object:NSApp];
	}
	return self;
}

- (void)applicationWillTerminate:(NSNotification*)aNotification
{
	[self synchronize];
}

- (std::vector<std::string>)charsets
{
	std::lock_guard<std::mutex> lock(_databaseMutex);
	return _database.charsets();
}

- (double)probabilityForData:(NSData*)data asCharset:(std::string const&)charset
{
	std::lock_guard<std::mutex> lock(_databaseMutex);
	return _database.probability((char const*)data.bytes, (char const*)data.bytes + data.length, charset);
}

- (void)learnData:(NSData*)data asCharset:(std::string const&)charset
{
	std::lock_guard<std::mutex> lock(_databaseMutex);
	_database.learn((char const*)data.bytes, (char const*)data.bytes + data.length, charset);
	self.needsSaveDatabase = YES;
}

- (void)synchronize
{
	std::lock_guard<std::mutex> lock(_databaseMutex);
	if(_needsSaveDatabase)
		_database.save(_path.fileSystemRepresentation);
	self.needsSaveDatabase = NO;
}

- (void)setNeedsSaveDatabase:(BOOL)flag
{
	if(_saveDatabaseTimer)
	{
		[_saveDatabaseTimer invalidate];
		_saveDatabaseTimer = nil;
	}

	if(_needsSaveDatabase = flag)
		_saveDatabaseTimer = [NSTimer scheduledTimerWithTimeInterval:5 target:self selector:@selector(saveDatabaseTimerDidFire:) userInfo:nil repeats:NO];
}

- (void)saveDatabaseTimerDidFire:(NSTimer*)aTimer
{
	[self synchronize];
}
@end

namespace encoding
{
	// ==============
	// = Public API =
	// ==============

	std::vector<std::string> charsets ()
	{
		return EncodingClassifier.sharedInstance.charsets;
	}

	double probability (char const* first, char const* last, std::string const& charset)
	{
		NSData* data = [NSData dataWithBytesNoCopy:(void*)first length:last - first freeWhenDone:NO];
		return [EncodingClassifier.sharedInstance probabilityForData:data asCharset:charset];
	}

	void learn (char const* first, char const* last, std::string const& charset)
	{
		NSData* data = [NSData dataWithBytesNoCopy:(void*)first length:last - first freeWhenDone:NO];
		return [EncodingClassifier.sharedInstance learnData:data asCharset:charset];
	}

} /* encoding */
