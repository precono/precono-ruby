# frozen_string_literal: true

require "mkmf"
require "rb_sys/mkmf"

create_rust_makefile("precono/precono_native")

# bindgen parses Ruby headers with libclang. Some Ruby builds (3.2 headers on
# Linux, MinGW Ruby headers on Windows) need an explicit <stdbool.h> include or
# the MinGW system include directory; the generated Makefile exports the value
# because cargo runs after this script exits.
def precono_windows_include_dir
  return nil unless RbConfig::CONFIG["host_os"] =~ /mingw|mswin/i

  cc = RbConfig::CONFIG["CC"].to_s.split.first
  candidates = []
  if cc
    if cc.include?("/") || cc.include?("\\")
      candidates << cc
    else
      ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).each do |dir|
        candidates << File.join(dir, cc)
        candidates << File.join(dir, "gcc.exe")
      end
    end
  end
  candidates.find do |path|
    next false unless File.file?(path) && File.executable?(path)

    include_dir = File.expand_path("../include", File.dirname(path))
    File.exist?(File.join(include_dir, "strings.h")) ? include_dir : false
  end
end

bindgen_args = [ENV["BINDGEN_EXTRA_CLANG_ARGS"].to_s]
unless bindgen_args.first.include?("stdbool.h")
  bindgen_args << "-include stdbool.h"
end
windows_include = precono_windows_include_dir
if windows_include
  bindgen_args << "-I#{File.expand_path(windows_include).tr("\\", "/")}"
end
combined = bindgen_args.reject(&:empty?).join(" ")
unless combined.empty?
  File.open("Makefile", "a") { |file| file.puts "\nexport BINDGEN_EXTRA_CLANG_ARGS := #{combined}" }
end
