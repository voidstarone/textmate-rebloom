// OSX::Keychain for Ruby 1.8, used by the SQL bundle.
//
// Replaces the Intel-only keychain.bundle of the Bundle Support bundle, whose source
// is not available, and so has the same methods, constants and errors.

#include <ruby.h>
#include <Security/Security.h>

#pragma clang diagnostic ignored "-Wdeprecated-declarations"

typedef struct
{
	VALUE account, server, path;
	UInt16 port;
	SecProtocolType protocol;
	SecAuthenticationType auth;
} item_t;

static VALUE option (VALUE options, char const* name)
{
	VALUE key = ID2SYM(rb_intern(name));
	return RTEST(rb_funcall(options, rb_intern("has_key?"), 1, key)) ? rb_funcall(options, rb_intern("fetch"), 1, key) : Qnil;
}

static VALUE required_string (VALUE options, char const* name)
{
	VALUE res = option(options, name);
	if(NIL_P(res))
		rb_raise(rb_eArgError, "%s required", name);
	return rb_funcall(res, rb_intern("to_s"), 0);
}

static FourCharCode four_char_code (VALUE str, char const* name)
{
	if(RSTRING_LEN(str) != 4)
		rb_raise(rb_eArgError, "%s must be four characters", name);
	unsigned char const* s = (unsigned char const*)RSTRING_PTR(str);
	return s[0] << 24 | s[1] << 16 | s[2] << 8 | s[3];
}

static item_t parse_options (VALUE options)
{
	item_t res;
	res.account  = required_string(options, "account");
	res.protocol = four_char_code(required_string(options, "protocol"), "protocol");
	res.server   = required_string(options, "server");

	// The constants in AuthenticationType are byte swapped, as they always were on Intel.
	VALUE auth = option(options, "auth");
	res.auth = NIL_P(auth) ? kSecAuthenticationTypeDefault : CFSwapInt32(four_char_code(rb_funcall(auth, rb_intern("to_s"), 0), "auth"));

	VALUE port = option(options, "port");
	res.port = NIL_P(port) ? 0 : NUM2INT(rb_funcall(port, rb_intern("to_i"), 0));

	VALUE path = option(options, "path");
	res.path = NIL_P(path) ? rb_str_new2("") : rb_funcall(path, rb_intern("to_s"), 0);
	return res;
}

static void check_status (OSStatus status)
{
	switch(status)
	{
		case errSecSuccess:           return;
		case errSecAuthFailed:        rb_raise(rb_eSecurityError, "Authorisation failed");
		case errSecNoDefaultKeychain: rb_raise(rb_eStandardError, "No default keychain found");
		case errSecDuplicateItem:     rb_raise(rb_eStandardError, "Duplicate item");
		case errSecItemNotFound:      rb_raise(rb_eStandardError, "Not found");
		case errSecDataTooLarge:      rb_raise(rb_eStandardError, "Too large");
		default:                      rb_raise(rb_eStandardError, "Unknown status %d", (int)status);
	}
}

static OSStatus find (item_t const* item, UInt32* length, void** password, SecKeychainItemRef* ref)
{
	return SecKeychainFindInternetPassword(NULL,
		RSTRING_LEN(item->server), RSTRING_PTR(item->server), 0, NULL,
		RSTRING_LEN(item->account), RSTRING_PTR(item->account),
		RSTRING_LEN(item->path), RSTRING_PTR(item->path),
		item->port, item->protocol, item->auth, length, password, ref);
}

static VALUE internet_password_for (VALUE self, VALUE options)
{
	item_t item = parse_options(options);
	UInt32 length  = 0;
	void* password = NULL;
	OSStatus status = find(&item, &length, &password, NULL);
	if(status == errSecItemNotFound)
		return Qnil;
	check_status(status);

	VALUE res = rb_str_new(password, length);
	SecKeychainItemFreeContent(NULL, password);
	return res;
}

static VALUE set_internet_password_for (VALUE self, VALUE options)
{
	item_t item = parse_options(options);
	VALUE password = required_string(options, "password");

	SecKeychainItemRef ref = NULL;
	OSStatus status = find(&item, NULL, NULL, &ref);
	if(status == errSecSuccess)
	{
		status = SecKeychainItemModifyAttributesAndData(ref, NULL, RSTRING_LEN(password), RSTRING_PTR(password));
		CFRelease(ref);
	}
	else if(status == errSecItemNotFound)
	{
		status = SecKeychainAddInternetPassword(NULL,
			RSTRING_LEN(item.server), RSTRING_PTR(item.server), 0, NULL,
			RSTRING_LEN(item.account), RSTRING_PTR(item.account),
			RSTRING_LEN(item.path), RSTRING_PTR(item.path),
			item.port, item.protocol, item.auth,
			RSTRING_LEN(password), RSTRING_PTR(password), NULL);
	}
	check_status(status);
	return Qtrue;
}

static VALUE destroy_internet_password_for (VALUE self, VALUE options)
{
	item_t item = parse_options(options);
	SecKeychainItemRef ref = NULL;
	OSStatus status = find(&item, NULL, NULL, &ref);
	if(status == errSecItemNotFound)
		return Qfalse;
	check_status(status);
	status = SecKeychainItemDelete(ref);
	CFRelease(ref);
	check_status(status);
	return Qtrue;
}

void Init_keychain (void)
{
	static struct { char const *name, *value; } const protocols[] =
	{
		{ "AFP",       "afp " }, { "AppleTalk",  "atlk" }, { "DAAP",      "daap" }, { "EPPC",     "eppc" },
		{ "FTP",       "ftp " }, { "FTPAccount", "ftpa" }, { "FTPProxy",  "ftpx" }, { "FTPS",     "ftps" },
		{ "HTTP",      "http" }, { "HTTPProxy",  "htpx" }, { "HTTPS",     "htps" }, { "HTTPSProxy", "htsx" },
		{ "IMAP",      "imap" }, { "IMAPS",      "imps" }, { "IPP",       "ipp " }, { "IRC",      "irc " },
		{ "IRCS",      "ircs" }, { "LDAP",       "ldap" }, { "LDAPS",     "ldps" }, { "NNTP",     "nntp" },
		{ "NNTPS",     "ntps" }, { "POP3",       "pop3" }, { "POP3S",     "pops" }, { "RTSP",     "rtsp" },
		{ "RTSPProxy", "rtsx" }, { "SMB",        "smb " }, { "SMTP",      "smtp" }, { "SOCKS",    "sox " },
		{ "SSH",       "ssh " }, { "Telnet",     "teln" }, { "TelnetS",   "tels" },
	}, authentications[] =
	{
		{ "DPA",       "aapd" }, { "Default",    "tlfd" }, { "HTMLForm",  "mrof" }, { "HTTPBasic", "ptth" },
		{ "HTTPDigest", "dtth" }, { "MSN",       "ansm" }, { "NTLM",      "mltn" }, { "RPA",      "aapr" },
	};

	VALUE keychain = rb_define_module_under(rb_define_module("OSX"), "Keychain");
	rb_define_module_function(keychain, "internet_password_for", internet_password_for, 1);
	rb_define_module_function(keychain, "set_internet_password_for", set_internet_password_for, 1);
	rb_define_module_function(keychain, "destroy_internet_password_for", destroy_internet_password_for, 1);

	VALUE protocolType = rb_define_module_under(keychain, "ProtocolType");
	for(size_t i = 0; i < sizeof(protocols) / sizeof(protocols[0]); ++i)
		rb_define_const(protocolType, protocols[i].name, rb_str_new2(protocols[i].value));

	VALUE authenticationType = rb_define_module_under(keychain, "AuthenticationType");
	for(size_t i = 0; i < sizeof(authentications) / sizeof(authentications[0]); ++i)
		rb_define_const(authenticationType, authentications[i].name, rb_str_new2(authentications[i].value));
}
