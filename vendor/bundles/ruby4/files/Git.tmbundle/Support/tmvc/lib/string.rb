# encoding: utf-8
# frozen_string_literal: false
class String
  # The string as valid UTF-8, for text that can be in any encoding, such as the contents of files.
  # Without this, matching it with a pattern raises an exception. Ruby 1.8 has no encodings.
  def to_utf8
    respond_to?(:scrub) ? dup.force_encoding("UTF-8").scrub : self
  end

  def constantize
    Object.module_eval("::" + self)
  end
  
  def underscore
    gsub(/(^|\b)[A-Z]/) { |l| l.downcase}.gsub(/[A-Z]/) { |l| "_#{l.downcase}" }.gsub("::", "/")
  end
  
  def classify
    gsub(/^[a-z]/) { |l| l.upcase}.gsub(/_[a-z]/) { |l| l[1..1].upcase}.gsub(/\b[a-z]/) {|l| l.upcase}.gsub("/", "::")
  end
end