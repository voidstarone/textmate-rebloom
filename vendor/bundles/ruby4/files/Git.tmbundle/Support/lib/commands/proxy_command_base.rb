# encoding: utf-8
# frozen_string_literal: false
module SCM
  class Git
    class CommandProxyBase
      attr_accessor :base
      def initialize(base)
        @base = base
      end
    end
  end
end
      