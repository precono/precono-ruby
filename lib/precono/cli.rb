# frozen_string_literal: true

require "json"
require "optparse"

module Precono
  # Command-line interface for the precono gem:
  #
  #   precono validate [--profile FILE]... [--registry FILE]... [--strict] FILE...
  #   precono canonicalize FILE
  #   precono collect --merge [--profile FILE]... [--registry FILE]... [--strict] [--output FILE] FILE...
  #   precono fix [--unsafe] [--in-place] DIAGNOSTICS_FILE ARTIFACT_FILE...
  #   precono migrate FILE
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

    # Raised when a parsed JSON document has the wrong shape for a command
    # (exit 1).
    class InvalidDocumentError < StandardError; end

    def self.run(argv, out: $stdout, err: $stderr)
      new(out: out, err: err).run(argv)
    end

    # Detect the Precono target type of a parsed JSON document from the
    # fields it carries (PS 0001 JSON adapter dispatch rules).
    def self.detect_target(document)
      Dispatch.document_target(document)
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
      when "-v", "--version", "version"
        @out.puts(Precono::VERSION)
        EXIT_OK
      when "schema"
        run_schema(args)
      when "validate"
        run_validate(args)
      when "canonicalize"
        run_canonicalize(args)
      when "collect"
        run_collect(args)
      when "fix"
        run_fix(args)
      when "migrate"
        run_migrate(args)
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
          collect       Collect Diagnostic messages from JSON/JSONL into one Diagnostics payload
          fix           Apply machine-applicable diagnostic fixes to artifact files
          migrate       Migrate a 0.1/0.2 Precono document to the 0.3.0 shape
          schema        List schema targets or print one embedded schema document
          version       Show the precono version

        Options:
          -h, --help     Show this help
          -v, --version  Show the precono version

        Run "precono COMMAND --help" for command-specific options.
      TEXT
    end

    def run_schema(argv)
      name = argv.shift
      unless argv.empty?
        @err.puts("precono schema: too many arguments")
        return EXIT_USAGE
      end
      names = Schema.schema_target_names
      if name.nil?
        names.each { |target| @out.puts(target) }
        return EXIT_OK
      end
      path = Schema.schema_target_path(name)
      if path.nil? || !File.file?(path)
        @err.puts("precono schema: unknown schema target #{name.inspect}")
        @err.puts("available: #{names.join(', ')}")
        return EXIT_USAGE
      end
      @out.write(File.read(path))
      EXIT_OK
    end

    def run_validate(argv)
      profile_paths = []
      registry_paths = []
      strict = false
      parser = OptionParser.new do |opts|
        opts.banner = "Usage: precono validate [--profile FILE]... [--registry FILE]... [--strict] FILE..."
        opts.separator ""
        opts.separator "Validate Precono JSON documents against the schema. The document type"
        opts.separator "is detected from its fields, in order:"
        opts.separator "  diagnostics            -> Diagnostics"
        opts.separator "  severity | code        -> Diagnostic"
        opts.separator "  channel | timestamp    -> LogEvent"
        opts.separator "  name | (level+source)  -> Channel"
        opts.separator "  message                -> StreamEnvelope"
        opts.separator "  tool | input_digest    -> Provenance"
        opts.separator "  policy keys            -> Policy"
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
        opts.on("--strict",
                "Also validate diagnostic codes against the profile code dictionary") do
          strict = true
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

        violations = validate_document(target, document, profiles, strict)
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

    def run_collect(argv)
      profile_paths = []
      registry_paths = []
      strict = false
      output_path = nil
      parser = OptionParser.new do |opts|
        opts.banner = "Usage: precono collect --merge [--profile FILE]... [--registry FILE]... " \
                      "[--strict] [--output FILE] FILE..."
        opts.separator ""
        opts.separator "Collect all Diagnostic messages from JSON or JSONL inputs (bare messages,"
        opts.separator "Diagnostics payloads or stream envelopes) in input order and write one"
        opts.separator "Diagnostics JSON payload."
        opts.separator ""
        opts.separator "Options:"
        opts.on("--merge", "Merge all collected diagnostics into one Diagnostics payload") do
          # merge is the only collect mode
        end
        opts.on("--profile FILE", "Profile fragment JSON file (repeatable)") do |path|
          profile_paths << path
        end
        opts.on("--registry FILE",
                "Profile-registry JSON file: a fragment, an array of fragments, or a " \
                "\"profiles\" map (repeatable)") do |path|
          registry_paths << path
        end
        opts.on("--strict",
                "Also validate diagnostic codes against the profile code dictionary") do
          strict = true
        end
        opts.on("--output FILE", "Write the Diagnostics payload to FILE instead of stdout") do |path|
          output_path = path
        end
        opts.on("-h", "--help", "Show this help") do
          @out.puts(opts)
          return EXIT_OK
        end
      end
      parser.parse!(argv)

      files = argv
      if files.empty?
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

      collected = []
      files.each do |path|
        begin
          documents = parse_documents(path)
        rescue InvalidJsonError => e
          @err.puts(e.message)
          failed = true
          next
        end

        documents.each do |document|
          target = self.class.detect_target(document)
          if target.nil?
            @err.puts("#{path}: cannot determine Precono message type")
            failed = true
            next
          end

          violations = validate_document(target, document, profiles, strict)
          unless violations.empty?
            failed = true
            violations.each { |violation| @out.puts(format_violation(path, violation)) }
            next
          end

          collected.concat(extract_diagnostics(target, document))
        end
      end

      return EXIT_INVALID if failed

      payload = Diagnostics.new(diagnostics: collected)
      json = JSON.generate(payload.to_h)
      if output_path.nil?
        @out.puts(json)
      else
        begin
          File.write(output_path, "#{json}\n")
        rescue SystemCallError, IOError => e
          raise UsageError, "cannot write #{output_path}: #{e.message}"
        end
      end
      EXIT_OK
    rescue UsageError => e
      @err.puts("precono collect: #{e.message}")
      EXIT_USAGE
    rescue OptionParser::ParseError => e
      @err.puts("precono collect: #{e.message}")
      @err.puts(parser)
      EXIT_USAGE
    end

    def run_fix(argv)
      unsafe = false
      in_place = false
      parser = OptionParser.new do |opts|
        opts.banner = "Usage: precono fix [--unsafe] [--in-place] DIAGNOSTICS_FILE ARTIFACT_FILE..."
        opts.separator ""
        opts.separator "Apply machine-applicable fixes from DIAGNOSTICS_FILE to ARTIFACT_FILEs."
        opts.separator "DIAGNOSTICS_FILE is a Diagnostics payload or a JSON array of diagnostics."
        opts.separator "Prints canonical JSON of the {sources, applied, skipped} result."
        opts.separator ""
        opts.separator "Options:"
        opts.on("--unsafe", 'Also apply fixes whose applicability is "unsafe"') do
          unsafe = true
        end
        opts.on("--in-place", "Rewrite changed artifact files in place") do
          in_place = true
        end
        opts.on("-h", "--help", "Show this help") do
          @out.puts(opts)
          return EXIT_OK
        end
      end
      parser.parse!(argv)

      if argv.length < 2
        @err.puts(parser)
        return EXIT_USAGE
      end

      diagnostics_path = argv.first
      artifact_paths = argv[1..]
      diagnostics = fix_diagnostics(parse_file(diagnostics_path))

      sources = {}
      artifact_paths.each do |path|
        begin
          sources[path] = File.binread(path).force_encoding(Encoding::UTF_8)
        rescue SystemCallError, IOError => e
          raise UsageError, "cannot read #{path}: #{e.message}"
        end
      end

      result = Precono.apply_fixes(sources, diagnostics, unsafe)

      if in_place
        result["sources"].each do |path, text|
          next unless text != sources[path]

          begin
            File.binwrite(path, text)
          rescue SystemCallError, IOError => e
            raise UsageError, "cannot write #{path}: #{e.message}"
          end
        end
      end

      @out.puts(Precono.canonical_json(result))
      EXIT_OK
    rescue InvalidJsonError => e
      @err.puts(e.message)
      EXIT_INVALID
    rescue InvalidDocumentError => e
      @err.puts("precono fix: #{e.message}")
      EXIT_INVALID
    rescue UsageError => e
      @err.puts("precono fix: #{e.message}")
      EXIT_USAGE
    rescue OptionParser::ParseError => e
      @err.puts("precono fix: #{e.message}")
      @err.puts(parser)
      EXIT_USAGE
    end

    def run_migrate(argv)
      parser = OptionParser.new do |opts|
        opts.banner = "Usage: precono migrate FILE"
        opts.separator ""
        opts.separator "Migrate a 0.1/0.2 Precono document to the 0.3.0 shape and print"
        opts.separator "its RFC 8785 (JCS) canonical JSON."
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

      document = parse_file(argv.first)
      @out.puts(Precono.canonical_json(Precono.migrate(document)))
      EXIT_OK
    rescue InvalidJsonError => e
      @err.puts(e.message)
      EXIT_INVALID
    rescue UsageError => e
      @err.puts("precono migrate: #{e.message}")
      EXIT_USAGE
    rescue OptionParser::ParseError => e
      @err.puts("precono migrate: #{e.message}")
      @err.puts(parser)
      EXIT_USAGE
    end

    # Extract the diagnostic list from a Diagnostics payload or a JSON array.
    def fix_diagnostics(document)
      case document
      when Array
        document
      when Hash
        items = document["diagnostics"]
        return items if items.is_a?(Array)

        raise InvalidDocumentError,
              "expected a Diagnostics payload or a JSON array of diagnostics"
      else
        raise InvalidDocumentError,
              "expected a Diagnostics payload or a JSON array of diagnostics"
      end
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

    # Read JSON or JSONL documents from one file: a single JSON document, a
    # JSON array of documents, or JSONL with one JSON value per non-blank line.
    def parse_documents(path)
      content =
        begin
          File.read(path)
        rescue Errno::ENOENT, Errno::EACCES, Errno::EISDIR, IOError => e
          raise UsageError, "cannot read #{path}: #{e.message}"
        end

      begin
        parsed = JSON.parse(content)
        return parsed.is_a?(Array) ? parsed : [parsed]
      rescue JSON::ParserError
        # fall through to JSONL parsing
      end

      documents = []
      content.each_line do |line|
        stripped = line.strip
        next if stripped.empty?

        begin
          documents << JSON.parse(stripped)
        rescue JSON::ParserError => e
          raise InvalidJsonError.new(path, e.message)
        end
      end
      documents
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

    def validate_document(target, document, profiles, strict = false)
      return Precono.validate(target, document) if profiles.empty?

      case target
      when "diagnostics"
        validate_diagnostics(document, profiles, strict)
      when "stream_envelope"
        validate_stream_envelope(document, profiles, strict)
      else
        Precono.validate_with_registry(target, document, profiles, strict: strict)
      end
    end

    # Validate a Diagnostics payload: schema validation on the wrapper plus
    # profile-registry validation of each diagnostic item, with pointers
    # relative to the collection (/diagnostics/<index>/...).
    def validate_diagnostics(document, profiles, strict = false)
      violations = Precono.validate("diagnostics", document)
      items = document.is_a?(Hash) ? document["diagnostics"] : nil
      if items.is_a?(Array)
        items.each_with_index do |item, index|
          Precono.validate_with_registry("diagnostic", item, profiles, strict: strict).each do |violation|
            violations << rebase(violation, "/diagnostics/#{index}")
          end
        end
      end
      violations.uniq { |violation| [violation.pointer, violation.keyword] }
    end

    # Validate a StreamEnvelope: schema validation of envelope and message,
    # plus profile-registry validation of diagnostic messages.
    def validate_stream_envelope(document, profiles, strict = false)
      violations = Precono.validate("stream_envelope", document)
      message = document.is_a?(Hash) ? document["message"] : nil
      if message.is_a?(Hash)
        case Dispatch.message_target(message)
        when "diagnostic"
          Precono.validate_with_registry("diagnostic", message, profiles, strict: strict).each do |violation|
            violations << rebase(violation, "/message")
          end
        when "diagnostics"
          items = message["diagnostics"]
          if items.is_a?(Array)
            items.each_with_index do |item, index|
              Precono.validate_with_registry("diagnostic", item, profiles, strict: strict).each do |violation|
                violations << rebase(violation, "/message/diagnostics/#{index}")
              end
            end
          end
        end
      end
      violations.uniq { |violation| [violation.pointer, violation.keyword] }
    end

    def rebase(violation, prefix)
      Violation.new(
        pointer: "#{prefix}#{violation.pointer}",
        keyword: violation.keyword,
        message: violation.message
      )
    end

    # Extract the Diagnostic models carried by a validated document.
    def extract_diagnostics(target, document)
      case target
      when "diagnostic"
        [Diagnostic.from_hash(document)]
      when "diagnostics"
        Diagnostics.from_hash(document).diagnostics
      when "stream_envelope"
        envelope = StreamEnvelope.from_hash(document)
        case envelope.message
        when Diagnostic then [envelope.message]
        when Diagnostics then envelope.message.diagnostics
        else []
        end
      else
        []
      end
    end

    def format_violation(path, violation)
      pointer = violation.pointer.empty? ? "/" : violation.pointer
      line = "#{path}: #{pointer} [#{violation.keyword}]"
      line += " #{violation.message}" unless violation.message.nil?
      line
    end
  end
end
