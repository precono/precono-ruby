# frozen_string_literal: true

# Keep the fallback path free of mkmf/compiler requirements: source installs
# without a Rust toolchain (or make) must still succeed and use the pure-Ruby
# implementation.
def precono_executable?(command)
  return false if command.nil? || command.empty?

  if command.include?("/") || command.include?("\\")
    return File.executable?(command)
  end

  exts = ["", ".exe", ".bat", ".cmd", RbConfig::CONFIG["EXEEXT"].to_s].uniq
  ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).any? do |dir|
    next false if dir.empty?

    exts.any? { |ext| File.executable?(File.join(dir, command + ext)) }
  end
end

def precono_tool_works?(command)
  return false unless precono_executable?(command)

  IO.popen([command, "--version"], err: [:child, :out], &:read)
  $?.success?
rescue SystemCallError
  false
end

def precono_rust_available?
  cargo = ENV["CARGO"].to_s
  cargo = "cargo" if cargo.empty?
  rustc = ENV["RUSTC"].to_s
  rustc = "rustc" if rustc.empty?
  precono_tool_works?(cargo) && precono_tool_works?(rustc)
end

def precono_make_available?
  make = ENV["MAKE"].to_s
  make = ENV["make"].to_s if make.empty?
  if make.empty?
    configure_args = RbConfig::CONFIG["configure_args"].to_s
    make = configure_args[/with-make-prog=(\w+)/, 1].to_s
  end
  make = RUBY_PLATFORM.include?("mswin") ? "nmake" : "make" if make.empty?
  precono_executable?(make.split.first)
end

def precono_skip_native(reason)
  warn "precono: #{reason}; installing the pure-Ruby implementation without the native extension."
  # Older RubyGems requires a Makefile and runs make; a no-op Makefile keeps
  # installation successful without cargo, a compiler, or Ruby headers.
  return unless precono_make_available?

  File.write("Makefile", <<~MAKE)
    # The native extension was skipped; precono uses its pure-Ruby implementation.
    .PHONY: all install clean
    all:
    install:
    clean:
  MAKE
end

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
  return false unless $?.success?
  return true if installed.lines.map(&:strip).include?(target)

  output = IO.popen(["rustup", "target", "add", target], err: [:child, :out], &:read)
  puts output
  unless $?.success?
    warn "precono: could not add Rust target #{target}; install it with `rustup target add #{target}`"
    return false
  end
  true
rescue SystemCallError
  false
end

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

def precono_configure_native
  windows_rust_target = precono_windows_rust_target
  if windows_rust_target && ENV["CARGO_BUILD_TARGET"].to_s.empty? && ENV["RUST_TARGET"].to_s.empty?
    unless precono_ensure_rust_target(windows_rust_target)
      return precono_skip_native("Rust target #{windows_rust_target} is not installed")
    end
    ENV["CARGO_BUILD_TARGET"] = windows_rust_target
  end

  create_rust_makefile("precono/precono_native")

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
  return if combined.empty?

  File.open("Makefile", "a") { |file| file.puts "\nexport BINDGEN_EXTRA_CLANG_ARGS := #{combined}" }
end

if precono_rust_available?
  begin
    require "mkmf"
    require "rb_sys/mkmf"
    precono_configure_native
  rescue LoadError => e
    precono_skip_native("native extension prerequisites unavailable (#{e.message})")
  rescue StandardError => e
    precono_skip_native("native extension configuration failed (#{e.class}: #{e.message})")
  end
else
  precono_skip_native("Rust toolchain (cargo/rustc) not found")
end
