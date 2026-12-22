# encoding: utf-8

# = plist
#
# This is the main file for plist. Everything interesting happens in
# Plist and Plist::Emit.
#
# Copyright 2006-2010 Ben Bleything and Patrick May
# Distributed under the MIT License
#

begin
  require 'cgi/escape' # all there is in Ruby 4
rescue LoadError
  require 'cgi'
end
require 'stringio'

require 'plist/generator'
require 'plist/parser'
require 'plist/version'
