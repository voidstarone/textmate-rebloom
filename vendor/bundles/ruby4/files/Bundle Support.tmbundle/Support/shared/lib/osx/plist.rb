# encoding: utf-8
# frozen_string_literal: false

# The interface of plist.bundle, for versions of Ruby which can't load it. Requiring “osx/plist”
# finds this file first. It lets plutil read and write the formats that aren’t XML.

if RUBY_VERSION == '1.8.7'
  require File.expand_path('../plist.bundle', __FILE__)
else
  require 'open3'
  require 'strscan'
  require 'time'
  require 'cgi/escape'

  module OSX
    class PropertyListError < StandardError; end

    module PropertyList
      FORMATS = { :xml1 => 'xml1', :binary1 => 'binary1' }

      module_function

      # Returns the object, or the object and its format if with_format is true
      def load(source, with_format = false)
        data = (source.respond_to?(:read) ? source.read : source.to_s).b
        object = data.start_with?('bplist00') ? BinaryReader.new(data).read : Reader.new(convert(data, 'xml1')).read
        return object unless with_format
        format = data.start_with?('bplist') ? :binary1 : data =~ /\A(\xEF\xBB\xBF)?\s*<[?!p]/n ? :xml1 : :openstep
        [object, format]
      end

      def dump(io, object, format = :xml1)
        io.write(object.to_plist(format))
      end

      def generate(object, format = :xml1)
        raise ArgumentError, 'Argument 2 must be one of :xml1, :binary1, or :openstep' unless FORMATS.key?(format)
        xml = %{<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n<plist version="1.0">\n#{node(object)}</plist>\n}
        format == :xml1 ? xml : convert(xml, FORMATS[format])
      end

      def convert(data, format)
        out, err, status = Open3.capture3('/usr/bin/plutil', '-convert', format, '-o', '-', '--', '-', :stdin_data => data, :binmode => true)
        raise PropertyListError, (err.empty? ? out : err).strip unless status.success?
        out
      end

      def node(object, indent = '')
        case object
        when Hash
          return "#{indent}<dict/>\n" if object.empty?
          "#{indent}<dict>\n" + object.map { |key, value| "#{indent}\t<key>#{text(key)}</key>\n" + node(value, indent + "\t") }.join + "#{indent}</dict>\n"
        when Array
          return "#{indent}<array/>\n" if object.empty?
          "#{indent}<array>\n" + object.map { |value| node(value, indent + "\t") }.join + "#{indent}</array>\n"
        when true, false then "#{indent}<#{object}/>\n"
        when Integer     then "#{indent}<integer>#{object}</integer>\n"
        when Float       then "#{indent}<real>#{object}</real>\n"
        when Time        then "#{indent}<date>#{object.getutc.strftime('%Y-%m-%dT%H:%M:%SZ')}</date>\n"
        when Symbol      then "#{indent}<string>#{text(object)}</string>\n"
        when String
          object.blob? ? "#{indent}<data>#{[object].pack('m0')}</data>\n" : "#{indent}<string>#{text(object)}</string>\n"
        else raise ArgumentError, 'An object in the argument tree could not be converted'
        end
      end

      def text(value)
        CGI.escapeHTML(value.to_s.dup.force_encoding('UTF-8').scrub)
      end

      # Reads binary property lists, as plutil can't convert those with null values
      class BinaryReader
        EPOCH = 978307200 # 2001-01-01

        def initialize(data)
          @data = data
          raise PropertyListError, 'Too short' if data.bytesize < 40
          @offset_size, @ref_size, count, @top, table = data[-32..-1].unpack('x6CCQ>Q>Q>')
          raise PropertyListError, 'Invalid trailer' if @offset_size.zero? || @ref_size.zero? || table + count * @offset_size > data.bytesize - 32
          @offsets = Array.new(count) { |i| integer(table + i * @offset_size, @offset_size) }
        end

        def read(index = @top, parents = [])
          offset = @offsets[index]
          raise PropertyListError, 'Invalid reference' if offset.nil? || offset >= @data.bytesize || parents.include?(index)
          type, size = @data.getbyte(offset).divmod(16)
          offset += 1
          if type >= 4 && size == 15
            length = 1 << (@data.getbyte(offset) & 15)
            size = integer(offset + 1, length)
            offset += 1 + length
          end

          case type
          when 0 then { 8 => false, 9 => true }[size]
          when 1 then integer(offset, 1 << size, size >= 3)
          when 2 then @data[offset, 1 << size].unpack(size == 2 ? 'g' : 'G').first
          when 3 then Time.at(EPOCH + @data[offset, 8].unpack('G').first)
          when 4 then bytes(offset, size).tap { |data| data.blob = true }
          when 5 then bytes(offset, size).force_encoding('UTF-8')
          when 6 then bytes(offset, size * 2).force_encoding('UTF-16BE').encode('UTF-8', :invalid => :replace, :undef => :replace)
          when 10, 12 then references(offset, size).map { |ref| read(ref, parents + [index]) }
          when 13
            values = references(offset, size * 2).map { |ref| read(ref, parents + [index]) }
            Hash[values.first(size).zip(values.last(size))]
          else raise PropertyListError, "Unknown type #{type}"
          end
        end

        private

        def bytes(offset, size)
          raise PropertyListError, 'Unexpected end' if offset + size > @data.bytesize
          @data[offset, size]
        end

        def integer(offset, size, signed = false)
          value = bytes(offset, size).each_byte.inject(0) { |sum, byte| sum << 8 | byte }
          signed && value[size * 8 - 1] == 1 ? value - (1 << size * 8) : value
        end

        def references(offset, count)
          bytes(offset, count * @ref_size)
          Array.new(count) { |i| integer(offset + i * @ref_size, @ref_size) }
        end
      end

      # Reads what plutil writes
      class Reader
        def initialize(xml)
          @scanner = StringScanner.new(xml.dup.force_encoding('UTF-8'))
          @scanner.scan_until(/<plist[^>]*>/)
        end

        def read
          @scanner.skip(/\s+/)
          return nil unless @scanner.scan(/<(\w+)(\/)?>/)
          tag, empty = @scanner[1], @scanner[2]
          case tag
          when 'true'  then true
          when 'false' then false
          when 'dict', 'array'
            values = []
            values << read until empty || @scanner.skip(/\s*<\/#{tag}>/)
            tag == 'dict' ? Hash[*values] : values
          else
            contents = empty ? '' : CGI.unescapeHTML(@scanner.scan_until(/<\/#{tag}>/)[0...-(tag.size + 3)])
            case tag
            when 'integer' then contents.to_i
            when 'real'    then contents.to_f
            when 'date'    then Time.iso8601(contents).localtime
            when 'data'    then contents.unpack('m').first.tap { |data| data.blob = true }
            else contents
            end
          end
        end
      end
    end
  end

  class Object
    def to_plist(format = :xml1)
      OSX::PropertyList.generate(self, format)
    end
  end

  class String
    # Tells if it's written as data instead of text
    def blob?
      @blob ? true : false
    end

    def blob=(flag)
      @blob = flag
    end
  end
end
