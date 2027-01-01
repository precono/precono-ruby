# frozen_string_literal: true

module Precono
  module Native
    LOADED = false unless const_defined?(:LOADED, false)
  end
end

begin
  require "precono/precono_native"
  module Precono
    module Native
      remove_const(:LOADED)
      LOADED = true
    end
  end
rescue LoadError
  # Native extension is not built in this source tree; the pure-Ruby engine is
  # used as a fallback until `rake compile` / gem installation builds it.
end
