# frozen_string_literal: true

module Precono
  # Deterministic text projection of diagnostics for agent contexts, with an
  # optional token budget measured in Unicode scalar values.
  module AgentContext
    module_function

    def to_agent_context(diagnostics, budget = nil)
      diagnostics = Projections.diagnostic_list(diagnostics)
      total = diagnostics.length
      return render(diagnostics, total) if budget.nil?

      shown = 0
      (0..total).each do |count|
        text = render(diagnostics.first(count), total)
        shown = count if token_count(text) <= budget
      end
      render(diagnostics.first(shown), total)
    end

    def render(diagnostics, total)
      text = +"precono diagnostics: #{diagnostics.length} of #{total}\n"
      diagnostics.each { |diagnostic| text << render_diagnostic(diagnostic) }
      text
    end

    def token_count(text)
      (text.each_char.count + 3) / 4
    end

    def render_diagnostic(diagnostic)
      message = diagnostic.message.to_s.gsub(/[\r\n]/, " ")
      text = +"- [#{diagnostic.severity}] #{diagnostic.code}: #{message}\n"

      location = diagnostic.location
      if location
        artifact = location.artifact
        artifact = "<unknown>" if artifact.nil? || artifact.empty?
        text << "  at #{artifact}#{position_suffix(location.range)}\n"
      end

      fix = fix_hash(diagnostic.fix)
      if fix
        applicability = fix["applicability"]
        if applicability.is_a?(String)
          text << "  fix(#{applicability})"
          rationale = fix["rationale"]
          text << ": #{rationale}" if rationale.is_a?(String) && !rationale.empty?
          text << "\n"
        end
      end

      text
    end

    def position_suffix(range)
      return "" unless range.is_a?(Range)

      position = range.start
      return "" if position.nil?

      unless position.line.nil?
        suffix = ":#{position.line}"
        suffix += ":#{position.column}" unless position.column.nil?
        return suffix
      end
      return "+#{position.offset}" unless position.offset.nil?

      ""
    end

    def fix_hash(fix)
      return nil unless fix.is_a?(Hash)

      Validator.stringify_keys(fix)
    end
  end
end
