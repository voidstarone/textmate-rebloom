#!/usr/bin/env ruby4
# encoding: utf-8
# frozen_string_literal: false
require File.dirname(__FILE__) + '/../environment.rb'
git = Git.new
command = ARGV.shift
case command
when "delete"
  file_path = ARGV.shift
  File.delete(git.path_for(file_path))
  puts "\000      #{file_path}asdf"
when "revert"
  file_path = ARGV.shift
  File.open("#{ENV['TMPDIR']}/output", "wb") {|f| f.puts ARGV.inspect}
  git.revert(file_path)
  puts "\000      #{file_path}"
end

