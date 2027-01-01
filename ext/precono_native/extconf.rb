# frozen_string_literal: true

require "mkmf"
require "rb_sys/mkmf"

# RubyInstaller builds Ruby with MinGW, while rustup's default Windows host
# toolchain targets MSVC. rb-sys rejects that ABI mismatch, so select the
# matching GNU target unless the caller configured one explicitly, and make
# sure the rustup target is installed for source installs.
def precono_windows_rust_target
  return nil unless RbConfig::CONFIG["host_os"] =~ /mingw/i

  if RbConfig::CONFIG["host_cpu"].to_s =~ /arm|aarch64/i || RUBY_PLATFORM =~ /aarch64|arm64/i
    "aarch64-pc-windows-gnullvm"
  else
    "x86_64-pc-windows-gnu"
  end
end

def precono_ensure_rust_target(target)
  installed = IO.popen(["rustup", "target", "list", "--installed"], err: [:child, :out], &:read)
  return unless $?.success?
  return if installed.lines.map(&:strip).include?(target)

  output = IO.popen(["rustup", "target", "add", target], err: [:child, :out], &:read)
  puts output
  warn "precono: could not add Rust target #{target}; install it with `rustup target add #{target}`" unless $?.success?
rescue SystemCallError
  nil
end

windows_rust_target = precono_windows_rust_target
if windows_rust_target && ENV["CARGO_BUILD_TARGET"].to_s.empty? && ENV["RUST_TARGET"].to_s.empty?
  ENV["CARGO_BUILD_TARGET"] = windows_rust_target
  precono_ensure_rust_target(windows_rust_target)
end

create_rust_makefile("precono/precono_native")

# bindgen parses Ruby headers with libclang. Some Ruby builds (3.2 headers on
# Linux, MinGW Ruby headers on Windows) need an explicit <stdbool.h> include or
# the MinGW system include directory; the generated Makefile exports the value
# because cargo runs after this script exits.
def precono_windows_include_dir
  return nil unless RbConfig::CONFIG["host_os"] =~ /mingw|mswin/i

  roots = []
  roots << File.join(ENV["RI_DEVKIT"], "ucrt64", "include") if ENV["RI_DEVKIT"]
  roots << File.join(ENV["RI_DEVKIT"], "mingw64", "include") if ENV["RI_DEVKIT"]
  prefix = RbConfig::CONFIG["prefix"].to_s
  roots << File.join(prefix, "msys64", "ucrt64", "include")
  roots << File.join(prefix, "msys64", "mingw64", "include")
  found = roots.find { |dir| File.exist?(File.join(dir, "strings.h")) }
  return found if found

  cc = RbConfig::CONFIG["CC"].to_s.split.first
  return nil unless cc

  exe = RbConfig::CONFIG["EXEEXT"].to_s
  names = [cc, "#{cc}#{exe}", "gcc#{exe}", "gcc.exe", "x86_64-w64-mingw32-gcc#{exe}",
           "x86_64-w64-mingw32-gcc.exe"].compact.uniq
  candidates = []
  if cc.include?("/") || cc.include?("\\")
    candidates << cc
    candidates << "#{cc}#{exe}" unless cc.end_with?(exe)
  end
  ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).each do |dir|
    names.each { |name| candidates << File.join(dir, name) }
  end
  candidates.find do |path|
    next false unless File.file?(path)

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
  triple = ENV["MINGW_CHOST"]
  if triple.nil? || triple.empty?
    triple = RbConfig::CONFIG["host_cpu"].to_s =~ /arm|aarch64/i ? "aarch64-w64-mingw32" : "x86_64-w64-mingw32"
  end
  bindgen_args << "--target=#{triple}"
end
combined = bindgen_args.reject(&:empty?).join(" ")
unless combined.empty?
  File.open("Makefile", "a") { |file| file.puts "\nexport BINDGEN_EXTRA_CLANG_ARGS := #{combined}" }
end
