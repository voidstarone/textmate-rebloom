# encoding: utf-8
# frozen_string_literal: false
require "#{ENV['TM_SUPPORT_PATH']}/private/track_usage.rb"

# Ruby 1.8 has no encodings. Later versions raise an exception for patterns with bytes when
# the string has other characters than ASCII, so give those patterns the bytes of the string.
def with_bytes_of(str)
	return yield(str) unless str.respond_to?(:force_encoding)
	yield(str.dup.force_encoding('BINARY')).force_encoding(str.encoding)
end

# escape text to make it useable in a shell script as one “word” (string)
def e_sh(str)
	with_bytes_of(str.to_s) do |bytes|
		bytes.gsub(/(?=[^a-zA-Z0-9_.\/\-\x7F-\xFF\n])/n, '\\').gsub(/\n/, "'\n'").sub(/^$/, "''")
	end
end

# escape text for use in a TextMate snippet
def e_sn(str)
	str.to_s.gsub(/(?=[$`\\])/, '\\')
end

# escape text for use in a TextMate snippet placeholder
def e_snp(str)
	str.to_s.gsub(/(?=[$`\\}])/, '\\')
end

# escape text for use in an AppleScript string
def e_as(str)
	str.to_s.gsub(/(?=["\\])/, '\\')
end

# URL escape a string but preserve slashes (idea being we have a file system path that we want to use with file://)
def e_url(str)
  with_bytes_of(str) do |bytes|
    bytes.gsub(/([^a-zA-Z0-9\/_.-]+)/n) { '%' + $1.unpack('H2' * $1.size).join('%').upcase }
  end
end

# Make string suitable for display as HTML, preserve spaces. Set :no_newline_after_br => true
# to cause “\n” to be substituted by “<br>” instead of “<br>\n”
def htmlize(str, opts = {})
  str = str.to_s
  str = str.scrub if str.respond_to?(:scrub) # can be text in another encoding
  str = str.gsub("&", "&amp;").gsub("<", "&lt;")
  str = str.gsub(/\t+/, '<span style="white-space:pre;">\0</span>')
  str = str.gsub(/(^ +)|( )( +)/) { "#$2#{'&nbsp;' * ($1 || $3).length}" }
  if opts[:no_newline_after_br].nil?
    str.gsub("\n", "<br>\n")
  else
    str.gsub("\n", "<br>")
  end
end
