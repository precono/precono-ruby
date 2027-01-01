# frozen_string_literal: true

module Precono
  module Native
    LOADED = false unless const_defined?(:LOADED, false)
  end
end

native_loaded =
  begin
    # Precompiled platform gems keep the extension under a Ruby ABI directory
    # (lib/precono/<major.minor>/precono_native); source builds from
    # `rake compile` place it directly under lib/precono.
    require "precono/#{RUBY_VERSION[/\A\d+\.\d+/]}/precono_native"
    true
  rescue LoadError
    begin
      require "precono/precono_native"
      true
    rescue LoadError
      false
    end
  end

if native_loaded
  module Precono
    module Native
      remove_const(:LOADED)
      LOADED = true
    end
  end
end
