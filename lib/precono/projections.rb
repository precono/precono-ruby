# frozen_string_literal: true

module Precono
  # Export projections of a Diagnostics payload into external formats:
  # SARIF 2.1.0, LSP 3.17 diagnostics and code actions, and OTLP JSON logs.
  module Projections
    module_function

    SARIF_LEVELS = { "error" => "error", "warning" => "warning",
                     "info" => "note", "hint" => "note" }.freeze
    LSP_SEVERITIES = { "error" => 1, "warning" => 2, "info" => 3, "hint" => 4 }.freeze
    OTLP_SEVERITIES = {
      "error" => [17, "ERROR"],
      "warning" => [13, "WARN"],
      "info" => [9, "INFO"],
      "hint" => [5, "DEBUG"]
    }.freeze

    # ---- SARIF -------------------------------------------------------------

    def to_sarif(diagnostics)
      list = diagnostic_list(diagnostics)
      rules = []
      seen = {}
      list.each do |diagnostic|
        next if seen[diagnostic.code]

        seen[diagnostic.code] = true
        rules << {
          "id" => diagnostic.code,
          "shortDescription" => { "text" => diagnostic.message }
        }
      end

      {
        "$schema" => "https://json.schemastore.org/sarif-2.1.0.json",
        "version" => "2.1.0",
        "runs" => [
          {
            "tool" => {
              "driver" => {
                "name" => "precono",
                "informationUri" => "https://www.precono.org",
                "rules" => rules
              }
            },
            "results" => list.map { |diagnostic| sarif_result(diagnostic) }
          }
        ]
      }
    end

    def sarif_result(diagnostic)
      result = {
        "ruleId" => diagnostic.code,
        "level" => SARIF_LEVELS.fetch(diagnostic.severity, "note"),
        "message" => { "text" => diagnostic.message },
        "partialFingerprints" => { "precono/v1" => Derived.content_key(diagnostic) }
      }

      location = diagnostic.location
      if location
        physical = {}
        physical["artifactLocation"] = { "uri" => location.artifact } unless location.artifact.nil?
        region = region_for_range(location.range)
        physical["region"] = region if region
        result["locations"] = [{ "physicalLocation" => physical }]
      end

      fixes = sarif_fixes(diagnostic)
      result["fixes"] = fixes unless fixes.empty?
      result
    end

    def sarif_fixes(diagnostic)
      fix = diagnostic.fix
      return [] unless fix.is_a?(Hash)

      diagnostic_artifact = diagnostic.location && diagnostic.location.artifact
      changes = []
      Array(fix["edits"]).each do |edit|
        next unless edit.is_a?(Hash)

        edit_location = edit["location"]
        next unless edit_location.is_a?(Hash)

        artifact = edit_location["artifact"] || diagnostic_artifact
        next if artifact.nil?

        replacement = { "insertedContent" => { "text" => edit["replacement"].to_s } }
        region = region_for_range(edit_location["range"])
        replacement["deletedRegion"] = region if region
        changes << {
          "artifactLocation" => { "uri" => artifact },
          "replacements" => [replacement]
        }
      end
      changes.empty? ? [] : [{ "artifactChanges" => changes }]
    end

    def region_for_range(range)
      return nil if range.nil?

      start_position, end_position = position_pairs(range)
      region = {}
      if start_position
        region["startLine"] = start_position["line"] unless start_position["line"].nil?
        region["startColumn"] = start_position["column"] unless start_position["column"].nil?
      end
      if end_position
        region["endLine"] = end_position["line"] unless end_position["line"].nil?
        region["endColumn"] = end_position["column"] unless end_position["column"].nil?
      end
      region.empty? ? nil : region
    end

    # ---- LSP ---------------------------------------------------------------

    def to_lsp(diagnostics, documents = {})
      diagnostic_list(diagnostics).filter_map do |diagnostic|
        location = diagnostic.location
        next if location.nil? || location.range.nil?

        {
          "range" => lsp_range(location.range, location.artifact, documents || {}),
          "severity" => LSP_SEVERITIES.fetch(diagnostic.severity, 1),
          "code" => diagnostic.code,
          "source" => diagnostic.source,
          "message" => diagnostic.message
        }
      end
    end

    def to_lsp_code_actions(diagnostics, documents = {})
      documents ||= {}
      actions = []
      diagnostic_list(diagnostics).each do |diagnostic|
        fix = diagnostic.fix
        next unless fix.is_a?(Hash)

        changes = {}
        Array(fix["edits"]).each do |edit|
          next unless edit.is_a?(Hash)

          location = edit["location"]
          next unless location.is_a?(Hash)

          artifact = location["artifact"]
          range = location["range"]
          next if artifact.nil? || range.nil?

          (changes[artifact] ||= []) << {
            "range" => lsp_range(range, artifact, documents),
            "newText" => edit["replacement"].to_s
          }
        end
        next if changes.empty?

        actions << {
          "title" => "Apply fix for #{diagnostic.code}",
          "kind" => "quickfix",
          "edit" => { "changes" => changes }
        }
      end
      actions
    end

    # ---- OTLP --------------------------------------------------------------

    def to_otlp(diagnostics)
      records = diagnostic_list(diagnostics).map do |diagnostic|
        severity_number, severity_text = OTLP_SEVERITIES.fetch(diagnostic.severity, [9, "INFO"])
        attributes = []
        attributes << string_attribute("precono.code", diagnostic.code)
        attributes << string_attribute("precono.severity", diagnostic.severity)
        attributes << string_attribute("precono.source", diagnostic.source)
        unless diagnostic.correlation_id.nil?
          attributes << string_attribute("precono.correlation_id", diagnostic.correlation_id)
        end

        location = diagnostic.location
        if location
          attributes << string_attribute("precono.location.artifact", location.artifact) unless location.artifact.nil?
          attributes << string_attribute("precono.location.pointer", location.pointer) unless location.pointer.nil?
          unless location.pointer_scheme.nil?
            attributes << string_attribute("precono.location.pointer_scheme", location.pointer_scheme)
          end
          attributes << string_attribute("precono.location.symbol", location.symbol) unless location.symbol.nil?
          if location.range
            append_range_attributes(attributes, location.range.start, "start")
            append_range_attributes(attributes, location.range.end, "end")
          end
        end

        {
          "severityNumber" => severity_number,
          "severityText" => severity_text,
          "body" => { "stringValue" => diagnostic.message },
          "attributes" => attributes
        }
      end

      {
        "resourceLogs" => [
          {
            "resource" => {
              "attributes" => [
                { "key" => "service.name", "value" => { "stringValue" => "precono" } }
              ]
            },
            "scopeLogs" => [
              { "scope" => { "name" => "precono" }, "logRecords" => records }
            ]
          }
        ]
      }
    end

    def append_range_attributes(attributes, position, side)
      return if position.nil?

      position_hash = position.respond_to?(:to_h) ? position.to_h : Validator.stringify_keys(position)
      %w[offset line column].each do |field|
        value = position_hash[field]
        next if value.nil?

        attributes << {
          "key" => "precono.location.range.#{side}.#{field}",
          "value" => { "intValue" => value.to_s }
        }
      end
    end

    def string_attribute(key, value)
      { "key" => key, "value" => { "stringValue" => value } }
    end

    # ---- LSP position conversion -------------------------------------------

    def lsp_range(range, artifact, documents)
      start_position, end_position = position_pairs(range)
      {
        "start" => lsp_position(start_position, artifact, documents),
        "end" => lsp_position(end_position, artifact, documents)
      }
    end

    def lsp_position(position, artifact, documents)
      return { "line" => 0, "character" => 0 } if position.nil?

      text = artifact.nil? ? nil : documents[artifact]
      offset = position["offset"]
      line = position["line"]
      column = position["column"]

      if !text.nil? && !offset.nil?
        computed_line, computed_character = offset_to_position(text.to_s, offset)
        { "line" => computed_line, "character" => computed_character }
      elsif !line.nil?
        { "line" => line - 1, "character" => (column || 1) - 1 }
      else
        { "line" => 0, "character" => 0 }
      end
    end

    # Convert a 0-based Unicode scalar-value offset into a 0-based line and
    # 0-based UTF-16 code-unit character over LF-normalised text.
    def offset_to_position(text, offset)
      normalized = text.gsub("\r\n", "\n").gsub("\r", "\n")
      prefix = offset <= 0 ? "" : normalized[0, offset].to_s
      line = prefix.count("\n")
      last_line = prefix.split("\n", -1).last.to_s
      character = last_line.codepoints.sum { |codepoint| codepoint > 0xFFFF ? 2 : 1 }
      [line, character]
    end

    # Return [start_hash, end_hash] for a Range model or JSON range hash.
    def position_pairs(range)
      start_position, end_position =
        if range.is_a?(Range)
          [range.start.to_h, range.end.to_h]
        elsif range.is_a?(Hash)
          input = Validator.stringify_keys(range)
          [position_hash(input["start"]), position_hash(input["end"])]
        else
          [nil, nil]
        end
      [start_position, end_position]
    end

    def position_hash(position)
      case position
      when nil then nil
      when Hash then Validator.stringify_keys(position)
      else position.respond_to?(:to_h) ? position.to_h : nil
      end
    end

    # ---- input normalisation -----------------------------------------------

    def diagnostic_list(diagnostics)
      case diagnostics
      when nil then []
      when Diagnostics then diagnostics.diagnostics
      when Diagnostic then [diagnostics]
      when Array
        diagnostics.map { |item| item.is_a?(Diagnostic) ? item : Diagnostic.from_hash(item) }
      when Hash
        input = Validator.stringify_keys(diagnostics)
        if input.key?("diagnostics")
          Diagnostics.from_hash(input).diagnostics
        else
          [Diagnostic.from_hash(input)]
        end
      else
        raise ArgumentError, "cannot project diagnostics from #{diagnostics.class}"
      end
    end
  end
end
