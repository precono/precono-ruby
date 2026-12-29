# frozen_string_literal: true

require "json"
require "optparse"

module Precono
  # Command-line interface for the precono gem:
  #
  #   precono validate [--profile FILE]... [--registry FILE]... FILE...
  #   precono canonicalize FILE
  class CLI
    EXIT_OK = 0
    EXIT_INVALID = 1
    EXIT_USAGE = 2

    # Raised for command-line misuse and unreadable input files (exit 2).
    class UsageError < StandardError; end

    # Raised when an input file is not valid JSON (exit 1).
    class InvalidJsonError < StandardError
      attr_reader :path

      def initialize(path, message)
        @path = path
        super("#{path}: invalid JSON: #{message}")
      end
    end

    def self.run(argv, out: $stdout, err: $stderr)
      new(out: out, err: err).run(argv)
    end

    # Detect the Precono target type of a parsed JSON document from the
    # fields it carries (PS 0001 JSON adapter dispatch rules).
    def self.detect_target(document)
      return nil unless document.is_a?(Hash)

      return "diagnostics" if document.key?("diagnostics")
      return "log_event" if document.key?("channel") && document.key?("timestamp")
      return "diagnostic" if document.key?("severity") && document.key?("code")
      return "channel" if document.key?("name") && document.key?("level") && document.key?("source")

      nil
    end

    def initialize(out: $stdout, err: $stderr)
      @out = out
      @err = err
    end

    def run(argv)
      args = argv.dup
      command = args.shift
      case command
      when nil, "-h", "--help"
        @out.puts(usage)
        EXIT_OK
      when "-v", "--version"
        @out.puts(Precono::VERSION)
        EXIT_OK
      when "validate"
        run_validate(args)
      when "canonicalize"
        run_canonicalize(args)
      else
        @err.puts("precono: unknown command: #{command}")
        @err.puts(usage)
        EXIT_USAGE
      end
    end

    private

    def usage
      <<~TEXT
        Usage: precono COMMAND [options]

        Commands:
          validate      Validate Precono JSON documents against the schema
          canonicalize  Print RFC 8785 (JCS) canonical JSON of a JSON document

        Options:
          -h, --help     Show this help
          -v, --version  Show the precono version

        Run "precono COMMAND --help" for command-specific options.
      TEXT
    end

    def run_validate(argv)
      profile_paths = []
      registry_paths = []
      parser = OptionParser.new do |opts|
        opts.banner = "Usage: precono validate [--profile FILE]... [--registry FILE]... FILE..."
        opts.separator ""
        opts.separator "Validate Precono JSON documents against the schema. The document type"
        opts.separator "is detected from its fields:"
        opts.separator "  diagnostics            -> Diagnostics"
        opts.separator "  channel + timestamp    -> LogEvent"
        opts.separator "  severity + code        -> Diagnostic"
        opts.separator "  name + level + source  -> Channel"
        opts.separator ""
        opts.separator "Options:"
        opts.on("--profile FILE", "Profile fragment JSON file (repeatable)") do |path|
          profile_paths << path
        end
        opts.on("--registry FILE",
                "Profile-registry JSON file: a fragment, an array of fragments, or a " \
                "\"profiles\" map (repeatable)") do |path|
          registry_paths << path
        end
        opts.on("-h", "--help", "Show this help") do
          @out.puts(opts)
          return EXIT_OK
        end
      end
      parser.parse!(argv)

      files = argv
      if files.empty? && profile_paths.empty? && registry_paths.empty?
        @err.puts(parser)
        return EXIT_USAGE
      end

      failed = false
      profiles = load_profiles(profile_paths + registry_paths) do |path, violation|
        failed = true
        @out.puts(format_violation(path, violation))
      end
      failed = true if profiles.nil?
      profiles ||= []

      files.each do |path|
        begin
          document = parse_file(path)
        rescue InvalidJsonError => e
          @err.puts(e.message)
          failed = true
          next
        end

        target = self.class.detect_target(document)
        if target.nil?
          @err.puts("#{path}: cannot determine Precono message type")
          failed = true
          next
        end

        violations = validate_document(target, document, profiles)
        next if violations.empty?

        failed = true
        violations.each { |violation| @out.puts(format_violation(path, violation)) }
      end

      failed ? EXIT_INVALID : EXIT_OK
    rescue UsageError => e
      @err.puts("precono validate: #{e.message}")
      EXIT_USAGE
    rescue OptionParser::ParseError => e
      @err.puts("precono validate: #{e.message}")
      @err.puts(parser)
      EXIT_USAGE
    end

    def run_canonicalize(argv)
      parser = OptionParser.new do |opts|
        opts.banner = "Usage: precono canonicalize FILE"
        opts.separator ""
        opts.separator "Print the RFC 8785 (JCS) canonical JSON of FILE."
        opts.on("-h", "--help", "Show this help") do
          @out.puts(opts)
          return EXIT_OK
        end
      end
      parser.parse!(argv)

      if argv.length != 1
        @err.puts(parser)
        return EXIT_USAGE
      end

      path = argv.first
      document = parse_file(path)

      @out.puts(Precono.canonical_json(document))
      EXIT_OK
    rescue InvalidJsonError => e
      @err.puts(e.message)
      EXIT_INVALID
    rescue UsageError => e
      @err.puts("precono canonicalize: #{e.message}")
      EXIT_USAGE
    rescue OptionParser::ParseError => e
      @err.puts("precono canonicalize: #{e.message}")
      @err.puts(parser)
      EXIT_USAGE
    end

    # Read and parse one JSON file.
    def parse_file(path)
      content = File.read(path)
      JSON.parse(content)
    rescue Errno::ENOENT, Errno::EACCES, Errno::EISDIR, IOError => e
      raise UsageError, "cannot read #{path}: #{e.message}"
    rescue JSON::ParserError => e
      raise InvalidJsonError.new(path, e.message)
    end

    # Load profile fragments from --profile and --registry files, yielding
    # [path, violation] for each profile-lint violation. Returns the flat
    # list of profile fragments, or nil when any file could not be parsed.
    def load_profiles(paths)
      profiles = []
      ok = true
      paths.each do |path|
        begin
          document = parse_file(path)
        rescue InvalidJsonError => e
          @err.puts(e.message)
          ok = false
          next
        end

        profile_fragments(document).each do |fragment|
          violations = Precono.validate_profile(fragment)
          violations.each { |violation| yield path, violation }
          profiles << fragment
        end
      end
      ok ? profiles : nil
    end

    # A profile file may hold one profile fragment, an array of fragments, or
    # a registry object with a "profiles" map (name => fragment) or array.
    def profile_fragments(document)
      if document.is_a?(Array)
        document
      elsif document.is_a?(Hash) && document.key?("profiles")
        value = document["profiles"]
        case value
        when Hash then value.values
        when Array then value
        else [document]
        end
      else
        [document]
      end
    end

    def validate_document(target, document, profiles)
      return Precono.validate(target, document) if profiles.empty?

      if target == "diagnostics"
        validate_diagnostics(document, profiles)
      else
        Precono.validate_with_registry(target, document, profiles)
      end
    end

    # Validate a Diagnostics payload: schema validation on the wrapper plus
    # profile-registry validation of each diagnostic item, with pointers
    # relative to the collection (/diagnostics/<index>/...).
    def validate_diagnostics(document, profiles)
      violations = Precono.validate("diagnostics", document)
      items = document.is_a?(Hash) ? document["diagnostics"] : nil
      if items.is_a?(Array)
        items.each_with_index do |item, index|
          Precono.validate_with_registry("diagnostic", item, profiles).each do |violation|
            violations << Violation.new(
              pointer: "/diagnostics/#{index}#{violation.pointer}",
              keyword: violation.keyword,
              message: violation.message
            )
          end
        end
      end
      violations.uniq { |violation| [violation.pointer, violation.keyword] }
    end

    def format_violation(path, violation)
      pointer = violation.pointer.empty? ? "/" : violation.pointer
      line = "#{path}: #{pointer} [#{violation.keyword}]"
      line += " #{violation.message}" unless violation.message.nil?
      line
    end
  end
end
