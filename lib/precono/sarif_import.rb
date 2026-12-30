# frozen_string_literal: true

module Precono
  # Ingests SARIF 2.1.0 logs and converts their results into a Precono
  # Diagnostics payload.
  module SarifImport
    module_function

    SKIPPED_KINDS = %w[pass notApplicable].freeze
    LEVEL_SEVERITIES = {
      "error" => "error",
      "warning" => "warning",
      "note" => "info",
      "none" => "hint"
    }.freeze

    # Accepts a single SARIF log object or an array of log objects. Logs
    # without a `runs` array contribute no diagnostics. Results with `kind`
    # `pass` or `notApplicable` are skipped.
    def from_sarif(sarif)
      logs = sarif.is_a?(Array) ? sarif : [sarif]
      diagnostics = []
      logs.each do |log|
        next unless log.is_a?(Hash)

        runs = log["runs"]
        next unless runs.is_a?(Array)

        runs.each { |run| diagnostics.concat(map_run(run)) }
      end
      {
        "schema_version" => Precono::SCHEMA_VERSION,
        "diagnostics" => diagnostics
      }
    end

    def map_run(run)
      return [] unless run.is_a?(Hash)

      results = run["results"]
      return [] unless results.is_a?(Array)

      driver = run["tool"].is_a?(Hash) ? run["tool"]["driver"] : nil
      driver = nil unless driver.is_a?(Hash)
      name = driver && driver["name"].is_a?(String) ? driver["name"] : ""
      source = normalize_identifier(name.empty? ? "sarif" : name, lower: true)
      rules = driver && driver["rules"].is_a?(Array) ? driver["rules"] : []

      results.each_with_object([]) do |result, diagnostics|
        next unless result.is_a?(Hash)
        next if SKIPPED_KINDS.include?(result["kind"])

        diagnostics << map_result(result, source, rules)
      end
    end

    def map_result(result, source, rules)
      raw, rule = resolve_rule(result, rules)
      raw ||= "SARIF_UNKNOWN"
      code = normalize_identifier(raw, lower: false)

      diagnostic = {
        "code" => code,
        "severity" => level_to_severity(resolve_level(result, rule)),
        "message" => resolve_message(result, rule, code),
        "source" => source
      }
      suppressions = result["suppressions"]
      diagnostic["status"] = "suppressed" if suppressions.is_a?(Array) && !suppressions.empty?
      location = first_location(result)
      diagnostic["location"] = location if location
      related = map_related(result, code)
      diagnostic["related"] = related unless related.empty?
      fix = map_fix(result)
      diagnostic["fix"] = fix if fix
      diagnostic["metadata"] = { "sarif_rule_id" => raw } if raw != code
      diagnostic
    end

    def resolve_rule(result, rules)
      raw = non_empty_string(result["ruleId"])
      rule =
        if raw
          rules.find { |candidate| candidate.is_a?(Hash) && candidate["id"] == raw }
        end
      if rule.nil?
        index = result["ruleIndex"]
        if index.is_a?(Integer) && index >= 0 && index < rules.length
          candidate = rules[index]
          if candidate.is_a?(Hash)
            rule = candidate
            raw ||= non_empty_string(rule["id"])
          end
        end
      end
      [raw, rule]
    end

    def resolve_level(result, rule)
      level = result["level"]
      return level if level.is_a?(String)

      if rule
        configuration = rule["defaultConfiguration"]
        if configuration.is_a?(Hash) && configuration["level"].is_a?(String)
          return configuration["level"]
        end
      end
      "warning"
    end

    def resolve_message(result, rule, code)
      message_text(result["message"]) ||
        (rule && message_text(rule["shortDescription"])) ||
        code
    end

    def level_to_severity(level)
      LEVEL_SEVERITIES.fetch(level, "warning")
    end

    def map_region(region)
      return nil unless region.is_a?(Hash)

      start_line = positive_int(region["startLine"])
      return nil unless start_line

      start_column = positive_int(region["startColumn"])
      end_line = positive_int(region["endLine"])
      end_column = positive_int(region["endColumn"])

      start_position = { "line" => start_line }
      start_position["column"] = start_column if start_column
      end_position = { "line" => end_line || start_line }
      if end_column
        end_position["column"] = end_column
      elsif start_column && (end_line.nil? || end_line == start_line)
        end_position["column"] = start_column
      end

      { "start" => start_position, "end" => end_position }
    end

    def map_location(physical)
      return nil unless physical.is_a?(Hash)

      location = {}
      uri = artifact_uri(physical)
      location["artifact"] = uri if uri
      range = map_region(physical["region"])
      location["range"] = range if range
      location.empty? ? nil : location
    end

    def first_location(result)
      locations = result["locations"]
      return nil unless locations.is_a?(Array)

      first = locations.first
      return nil unless first.is_a?(Hash)

      map_location(first["physicalLocation"])
    end

    def map_related(result, code)
      related_locations = result["relatedLocations"]
      return [] unless related_locations.is_a?(Array)

      related_locations.each_with_object([]) do |item, mapped|
        next unless item.is_a?(Hash)

        message = message_text(item["message"])
        location = map_location(item["physicalLocation"])
        next if message.nil? && location.nil?

        entry = { "code" => code }
        entry["message"] = message if message
        entry["location"] = location if location
        mapped << entry
      end
    end

    def map_fix(result)
      fixes = result["fixes"]
      return nil unless fixes.is_a?(Array)

      fix = fixes.first
      return nil unless fix.is_a?(Hash)

      edits = map_artifact_changes(fix["artifactChanges"])
      return nil if edits.empty?

      mapped = { "applicability" => "unsafe" }
      rationale = message_text(fix["description"])
      mapped["rationale"] = rationale if rationale
      mapped["edits"] = edits
      mapped
    end

    def map_artifact_changes(changes)
      return [] unless changes.is_a?(Array)

      changes.each_with_object([]) do |change, edits|
        next unless change.is_a?(Hash)

        uri = artifact_uri(change)
        next unless uri

        replacements = change["replacements"]
        next unless replacements.is_a?(Array)

        replacements.each do |replacement|
          next unless replacement.is_a?(Hash)

          range = map_region(replacement["deletedRegion"])
          next unless range

          edit = { "location" => { "artifact" => uri, "range" => range } }
          inserted = replacement["insertedContent"]
          if inserted.is_a?(Hash)
            text = non_empty_string(inserted["text"])
            edit["replacement"] = text if text
          end
          edits << edit
        end
      end
    end

    def artifact_uri(physical)
      artifact = physical["artifactLocation"]
      return nil unless artifact.is_a?(Hash)

      non_empty_string(artifact["uri"])
    end

    def message_text(message)
      return nil unless message.is_a?(Hash)

      %w[text markdown].each do |key|
        text = non_empty_string(message[key])
        return text if text
      end
      nil
    end

    def positive_int(value)
      value if value.is_a?(Integer) && value >= 1
    end

    def non_empty_string(value)
      value.dup if value.is_a?(String) && !value.empty?
    end

    def normalize_identifier(raw, lower:)
      mapped = lower ? raw.tr("A-Z", "a-z") : raw.tr("a-z", "A-Z")
      out = +""
      mapped.each_char do |character|
        if character.match?(/[A-Za-z0-9]/)
          out << character
        elsif !out.empty? && !out.end_with?("_")
          out << "_"
        end
      end
      trimmed = out.sub(/\A_+/, "").sub(/_+\z/, "")
      if lower
        return "sarif" if trimmed.empty?
        return "sarif_#{trimmed}" unless trimmed.match?(/\A[a-z]/)
      else
        return "SARIF_UNKNOWN" if trimmed.empty?
        return "SARIF_#{trimmed}" unless trimmed.match?(/\A[A-Z]/)
      end
      trimmed
    end
  end
end
