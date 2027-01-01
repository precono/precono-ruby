# frozen_string_literal: true

require "mkmf"
require "rb_sys/mkmf"

# Ruby 3.2 headers use bool without including <stdbool.h> themselves in some
# builds; force the include when bindgen parses Ruby headers. Harmless on
# every Ruby version.
extra = ENV["BINDGEN_EXTRA_CLANG_ARGS"].to_s
unless extra.include?("stdbool.h")
  ENV["BINDGEN_EXTRA_CLANG_ARGS"] = [extra, "-include stdbool.h"].reject(&:empty?).join(" ")
end

create_rust_makefile("precono/precono_native")
