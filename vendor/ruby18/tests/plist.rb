# The extensions that bundles load by path from the Bundle Support bundle.
require ENV['TM_SUPPORT_PATH'] + '/lib/osx/plist'
require ENV['TM_SUPPORT_PATH'] + '/lib/osx/keychain'

plist = OSX::PropertyList.load('{ a = ( 1, "x y" ); b = { c = d; }; }')
p plist.sort

time = Time.at(1_000_000_000)
all  = { 'i' => 42, 'neg' => -7, 'f' => 1.5, 't' => true, 'n' => false, 's' => "\303\274", 'a' => [1, [2, []]], 'd' => time }
[:xml1, :binary1].each { |format| p OSX::PropertyList.load(all.to_plist(format)).sort == all.sort }

blob = "\000\377"
blob.blob = true
copy = OSX::PropertyList.load({ 'x' => blob }.to_plist)['x']
p copy, copy.blob?

p OSX::PropertyList.load(all.to_plist, true).last
begin
  OSX::PropertyList.load('{ %s%n')
rescue OSX::PropertyListError => e
  puts e.class
end

p OSX::Keychain.singleton_methods.sort
p OSX::Keychain::ProtocolType.constants.sort.map { |name| OSX::Keychain::ProtocolType.const_get(name) }
p OSX::Keychain::AuthenticationType.constants.sort.map { |name| OSX::Keychain::AuthenticationType.const_get(name) }
[{ }, { :account => 'a' }, { :account => 'a', :protocol => 'mysq' }].each do |options|
  begin
    OSX::Keychain.internet_password_for(options)
  rescue ArgumentError => e
    puts e.message
  end
end
p OSX::Keychain.internet_password_for(:account => 'nobody', :server => 'textmate.invalid', :protocol => 'mysq')

# Not with the original, which raises RangeError
raise 'Large integer' unless OSX::PropertyList.load({ 'x' => 2**40 }.to_plist)['x'] == 2**40
