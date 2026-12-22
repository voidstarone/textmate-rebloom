require "#{ENV['TM_SUPPORT_PATH']}/private/track_usage.rb"
#
# String helpers for build command tokenization.
#
class String

	# strscan was not bundled with Ruby 1.6, so we need to roll our own.
	# This is actually not much more code than the equivalent strscan code,
	# I believe, but it's more intricate than a strscan version would be.
	def next_token
		out_token = String.new
		state = :normal
		
		bytes = self.unpack('C*')
		(bytes[@happy_token_offset..-1] || []).each do |byte|
			
			char = [byte].pack('C')
			
			@happy_token_offset += 1
			
			case state
				when :singlequote
					if char == '\''
						state = :normal
					else
						out_token += char
					end
				when :doublequote
					if char == '"'
						state = :normal
					else
						out_token += char
					end
				when :ignore_next
					out_token += char
					state = :normal
				when :normal
					state = case char
						when '\\'
							:ignore_next
						when '\''
							:singlequote
						when '"'
							:doublequote
						when /\s/
							break
						else
							out_token += char
							:normal
					end
			end
		end
		
		out_token.respond_to?(:force_encoding) ? out_token.force_encoding(encoding) : out_token
	end
	
	# return a list of tokens.
	# Token delimiters are double-quotes and whitespace, except for whitespace within double-quotes.
	def tokenize
		out_tokens = Array.new
		
		@happy_token_offset = 0
		until @happy_token_offset >= (self.unpack('C*').length - 1)
			out_tokens << next_token
		end
		
		out_tokens.reject {|token| token.empty? }
	end
	
	# insert escape sequences where needed
	def quote_filename_for_shell
		# On bytes, as a filename can have any encoding
		outname = self.unpack('C*').map do |byte|
			char = [byte].pack('C')
			byte < 0x7F && char !~ /[\w\-+=\/]/ ? "\\" + char : char
		end.join
		outname.respond_to?(:force_encoding) ? outname.force_encoding(encoding) : outname
	end
		
end

class Array
	def quote_for_shell_arguments
		self.collect{|path| path.quote_filename_for_shell}.join(" ")
	end
end

module TextMate
	
	# parse TM environment variables
	def TextMate.selected_paths_array
		paths = nil
		paths = ENV['TM_SELECTED_FILES'].dup.tokenize if ENV.has_key?('TM_SELECTED_FILES')

		if ENV.has_key?('TM_FILEPATH') and paths.nil?
			paths = [ENV['TM_FILEPATH']]
#			if paths.nil?
#				paths = [ENV['TM_FILEPATH']]
#			else 
#				paths.push ENV['TM_FILEPATH']
#			end
		end

		if paths.nil?
			paths = [ ]
		end

		paths
	end

	def TextMate.selected_paths_for_shell
		selected_paths_array.quote_for_shell_arguments
	end

end
