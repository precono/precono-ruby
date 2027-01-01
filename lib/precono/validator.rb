# frozen_string_literal: true

module Precono
  # Schema-driven validator for the Precono JSON Schema subset (type, required,
  # properties, additionalProperties, items, enum, pattern, minLength, minimum,
  # maximum, minProperties, format date-time, $ref), plus the profile lint
  # rules and profile-registry checks.
  class Validator
    DATE_TIME = /\A\d{4}-\d{2}-\d{2}[Tt]\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:[Zz]|[+-]\d{2}:\d{2})\z/
    EXTENSION_KEY = /\A[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*\z/

    def self.stringify_keys(hash)
      return hash unless hash.is_a?(Hash)

      hash.each_with_object({}) { |(key, value), out| out[key.to_s] = value }
    end

    def self.json_payload(value)
      JSON.generate(value)
    rescue JSON::JSONError, TypeError, ArgumentError
      nil
    end

    def self.native_violations(raw)
      JSON.parse(raw).map do |item|
        Violation.new(
          pointer: item["pointer"],
          keyword: item["keyword"],
          message: item["message"]
        )
      end
    end

    # Validate a JSON-shaped hash against the schema for +target+.
    def validate(target, input)
      target_name = target.to_s
      Schema.document_for(target_name)
      if Precono::Native::LOADED
        payload = self.class.json_payload(input)
        if payload
          begin
            return self.class.native_violations(
              Precono::Native.validate(target_name, payload)
            )
          rescue ArgumentError
            # Values JSON cannot represent in the Rust core (for example
            # oversized integers) fall back to the pure-Ruby validator.
          end
        end
      end
      document = Schema.document_for(target)
      errors = validate_schema(document, input, "", document)
      if target.to_s == "stream_envelope"
        errors.concat(stream_message_errors(input))
      end
      errors
    end

    # Validate a profile fragment: metaschema plus namespace ownership lint.
    def validate_profile(profile)
      if Precono::Native::LOADED
        payload = self.class.json_payload(profile)
        if payload
          begin
            return self.class.native_violations(
              Precono::Native.validate_profile(payload)
            )
          rescue ArgumentError
            # Fall back to the pure-Ruby validator for values JSON cannot
            # represent in the Rust core.
          end
        end
      end
      return [Violation.new(pointer: "", keyword: "type")] unless profile.is_a?(Hash)

      validate("profile", profile) + profile_lint(profile)
    end

    # Validate a message against a list of registered profile fragments.
    def validate_with_registry(target, input, profiles, strict: false)
      target_name = target.to_s
      Schema.document_for(target_name)
      if Precono::Native::LOADED
        input_payload = self.class.json_payload(input)
        profiles_payload = self.class.json_payload(Array(profiles))
        if input_payload && profiles_payload
          begin
            return self.class.native_violations(
              Precono::Native.validate_with_registry(
                target_name, input_payload, profiles_payload, strict ? true : false
              )
            )
          rescue ArgumentError
            # Fall back to the pure-Ruby validator for values JSON cannot
            # represent in the Rust core.
          end
        end
      end
      errors = validate(target, input)
      errors + registry_errors(target, input, profiles, strict)
    end

    # A stream envelope's message is validated against the message target
    # detected by dispatch; errors are reported under /message.
    def stream_message_errors(input)
      return [] unless input.is_a?(Hash) && input.key?("message")
      return [] unless input["message"].is_a?(Hash)

      message = input["message"]
      target = Dispatch.message_target(message)
      return [violation("/message", "type")] if target.nil?

      document = Schema.document_for(target)
      validate_schema(document, message, "/message", document)
    end

    # Validate +value+ against a JSON Schema node. Returns an array of
    # Precono::Violation.
    def validate_schema(schema, value, pointer = "", root = nil)
      return [] if schema.nil? || schema == true

      if schema["$ref"]
        ref = schema["$ref"]
        if ref.start_with?("#")
          return validate_schema(resolve_fragment(root, ref), value, pointer, root)
        end

        loaded = Schema.resolve_ref(ref)
        return validate_schema(loaded, value, pointer, loaded)
      end

      errors = []
      if schema["type"]
        types = Array(schema["type"])
        return [violation(pointer, "type")] unless types.any? { |type| type_matches?(type, value) }
      end

      errors << violation(pointer, "enum") if schema.key?("enum") && !schema["enum"].include?(value)
      errors.concat(validate_object(schema, value, pointer, root)) if value.is_a?(Hash)

      if value.is_a?(Array) && schema["items"].is_a?(Hash)
        value.each_with_index do |item, index|
          errors.concat(validate_schema(schema["items"], item, "#{pointer}/#{index}", root))
        end
      end

      if value.is_a?(String)
        errors << violation(pointer, "minLength") if schema["minLength"] && value.length < schema["minLength"]
        errors << violation(pointer, "pattern") if schema["pattern"] && !Regexp.new(schema["pattern"]).match?(value)
        errors << violation(pointer, "format") if schema["format"] == "date-time" && !DATE_TIME.match?(value)
      end

      if (value.is_a?(Integer) || value.is_a?(Float)) && schema["minimum"] && value < schema["minimum"]
        errors << violation(pointer, "minimum")
      end
      if (value.is_a?(Integer) || value.is_a?(Float)) && schema["maximum"] && value > schema["maximum"]
        errors << violation(pointer, "maximum")
      end

      errors
    end

    # Namespace ownership lint rules applied to a profile fragment on top of
    # its metaschema validation.
    def profile_lint(profile)
      errors = []
      return errors unless profile.is_a?(Hash)

      name = profile["profile"]
      source = profile["source"]
      prefixes = (Array(profile["code_prefixes"]) + ["#{source.to_s.upcase}_"]).uniq

      codes = profile["codes"]
      if codes.is_a?(Hash)
        codes.each_key do |code|
          errors << violation("/codes/#{code}", "namespace") unless prefixes.any? { |prefix| code.start_with?(prefix) }
        end
      end

      extensions = profile["extensions"]
      if extensions.is_a?(Hash)
        extensions.each_key do |key|
          namespaced = name.is_a?(String) && key.match?(/\A#{Regexp.escape(name)}\.[a-z][a-z0-9_]*\z/)
          errors << violation("/extensions/#{key}", "namespace") unless namespaced
        end
      end

      Array(profile["channels"]).each_with_index do |channel, index|
        next unless channel.is_a?(Hash)

        channel_name = channel["name"]
        if channel_name.is_a?(String)
          first = channel_name.split(".").first
          errors << violation("/channels/#{index}/name", "namespace") unless [source, name].include?(first)
        end
        if channel.key?("source") && channel["source"] != source
          errors << violation("/channels/#{index}/source", "const")
        end
      end

      errors
    end

    private

    def resolve_fragment(root, ref)
      node = root
      ref.delete_prefix("#").split("/").reject(&:empty?).each do |token|
        token = token.gsub("~1", "/").gsub("~0", "~")
        node = node.is_a?(Hash) ? node[token] : nil
      end
      node
    end

    def violation(pointer, keyword)
      Violation.new(pointer: pointer, keyword: keyword)
    end

    def validate_object(schema, value, pointer, root = nil)
      errors = []
      if schema["minProperties"] && value.size < schema["minProperties"]
        errors << violation(pointer, "minProperties")
      end

      Array(schema["required"]).each do |prop|
        errors << violation("#{pointer}/#{prop}", "required") unless value.key?(prop)
      end

      properties = schema["properties"] || {}
      properties.each do |prop, sub_schema|
        next unless value.key?(prop)

        errors.concat(validate_schema(sub_schema, value[prop], "#{pointer}/#{prop}", root))
      end

      extra = schema["additionalProperties"]
      if extra == false || extra.is_a?(Hash)
        value.each do |key, sub_value|
          next if properties.key?(key)

          if extra == false
            errors << violation("#{pointer}/#{key}", "additionalProperties")
          else
            errors.concat(validate_schema(extra, sub_value, "#{pointer}/#{key}", root))
          end
        end
      end

      errors
    end

    def type_matches?(type, value)
      case type
      when "object" then value.is_a?(Hash)
      when "array" then value.is_a?(Array)
      when "string" then value.is_a?(String)
      when "integer" then value.is_a?(Integer)
      when "number" then value.is_a?(Integer) || value.is_a?(Float)
      when "boolean" then value == true || value == false
      when "null" then value.nil?
      else true
      end
    end

    def registry_errors(target, input, profiles, strict = false)
      errors = []
      return errors unless target.to_s == "diagnostic" && input.is_a?(Hash)

      by_source = {}
      extensions = {}
      Array(profiles).each do |profile|
        next unless profile.is_a?(Hash)

        by_source[profile["source"]] = profile
        next unless profile["extensions"].is_a?(Hash)

        profile["extensions"].each { |key, declaration| extensions[key] = declaration }
      end

      source = input["source"]
      profile = by_source[source]
      if profile.nil?
        errors << violation("/source", "unregistered_source")
      else
        prefixes = (Array(profile["code_prefixes"]) + ["#{source.to_s.upcase}_"]).uniq
        code = input["code"]
        if code.is_a?(String) && prefixes.none? { |prefix| code.start_with?(prefix) }
          errors << violation("/code", "namespace")
        end
        errors.concat(strict_code_errors(profile, code)) if strict
      end

      errors.concat(extension_errors(input["metadata"], "/metadata", extensions))

      location = input["location"]
      errors.concat(extension_errors(location, "/location", extensions)) if location.is_a?(Hash)

      errors
    end

    # Strict registry mode: a diagnostic code must be declared by the source's
    # profile code dictionary (or be an alias of a declared code), and a code
    # resolving to a deprecated entry is flagged.
    def strict_code_errors(profile, code)
      codes = profile["codes"]
      return [] unless codes.is_a?(Hash) && !codes.empty?
      return [] unless code.is_a?(String)

      canonical =
        if codes.key?(code)
          code
        else
          codes.find do |_key, entry|
            entry.is_a?(Hash) && Array(entry["aliases"]).include?(code)
          end&.first
        end
      return [violation("/code", "unknown_code")] if canonical.nil?

      entry = codes[canonical]
      return [violation("/code", "deprecated_code")] if entry.is_a?(Hash) && entry["deprecated"] == true

      []
    end

    def extension_errors(fields, pointer, extensions)
      errors = []
      return errors unless fields.is_a?(Hash)

      fields.each do |key, value|
        next unless key.is_a?(String) && EXTENSION_KEY.match?(key)

        declaration = extensions[key]
        if declaration.nil?
          errors << violation("#{pointer}/#{key}", "undeclared_extension")
        else
          declared_type = declaration.is_a?(Hash) ? declaration["type"] : nil
          errors << violation("#{pointer}/#{key}", "type") unless type_matches?(declared_type, value)
        end
      end
      errors
    end
  end
end
