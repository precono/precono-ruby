# frozen_string_literal: true

require "time"
require "digest"

module Precono
  # A portable policy document: filter levels, routing to sinks, severity
  # escalation, expiring suppressions, deterministic sampling and a budget.
  class Policy < Data.define(
    :schema_version, :filter, :routing, :escalations, :suppressions,
    :sampling, :budget,
    :filter_rules, :routing_rules, :escalation_rules, :suppression_rules
  )
    LEVEL_ORDER = %w[trace debug info warn error fatal].freeze
    SEVERITY_ORDER = %w[hint info warning error].freeze
    SEVERITY_LEVELS = {
      "hint" => "debug", "info" => "info", "warning" => "warn", "error" => "error"
    }.freeze
    SINK_PATTERN = /\A[a-z][a-z0-9+.-]*:\/\//

    class << self
      # Parse a filter expression: comma-separated selector=level rules.
      def parse_filter(expression, pointer: "/filter")
        raise grammar_error(pointer, "invalid filter grammar") unless expression.is_a?(String)

        rules = expression.split(",", -1).map do |raw|
          rule = raw.strip
          raise grammar_error(pointer, "invalid filter grammar") if rule.empty?

          selector_expr, level_expr = rule.split("=", 2)
          selector_expr = selector_expr.to_s.strip
          level_expr = level_expr.to_s.strip
          unless Selector.valid?(selector_expr) && LEVEL_ORDER.include?(level_expr)
            raise grammar_error(pointer, "invalid filter grammar")
          end

          FilterRule.new(selector: Selector.parse(selector_expr), level: level_expr)
        end
        raise grammar_error(pointer, "invalid filter grammar") if rules.empty?

        rules
      end

      # Parse a routing expression: comma-separated selector=>sink rules.
      def parse_routing(expression, pointer: "/routing")
        raise grammar_error(pointer, "invalid routing grammar") unless expression.is_a?(String)

        rules = expression.split(",", -1).map do |raw|
          rule = raw.strip
          raise grammar_error(pointer, "invalid routing grammar") if rule.empty?

          selector_expr, sink = rule.split("=>", 2)
          selector_expr = selector_expr.to_s.strip
          sink = sink.to_s.strip
          unless Selector.valid?(selector_expr) && SINK_PATTERN.match?(sink)
            raise grammar_error(pointer, "invalid routing grammar")
          end

          RoutingRule.new(selector: Selector.parse(selector_expr), sink: sink)
        end
        raise grammar_error(pointer, "invalid routing grammar") if rules.empty?

        rules
      end

      # Validate and parse a policy document.
      def from_hash(doc)
        input = Validator.stringify_keys(doc)
        violations = Precono.validate("policy", input)
        raise ValidationError.new(violations) unless violations.empty?

        new(
          schema_version: input.fetch("schema_version", Precono::SCHEMA_VERSION),
          filter: input["filter"],
          routing: input["routing"],
          escalations: input["escalations"],
          suppressions: input["suppressions"],
          sampling: input["sampling"],
          budget: input["budget"]
        )
      end

      def from_json(json)
        parsed = JSON.parse(json)
        raise ValidationError.new([Violation.new(pointer: "", keyword: "type")]) unless parsed.is_a?(Hash)

        from_hash(parsed)
      end

      # Evaluate a policy against one message at instant +now+ (RFC 3339).
      def evaluate(policy, message, now)
        policy = coerce(policy)
        type, access = message_access(message)
        canonical = message.is_a?(Hash) ? message : message.to_h
        candidates = candidates_for(type, access)

        severity = effective_severity(policy, type, access, candidates)
        sinks = routing_sinks(policy, candidates)

        reason = nil
        if filtered?(policy, type, access, severity, candidates)
          reason = "filter"
        elsif suppressed?(policy, candidates, now)
          reason = "suppression"
        elsif sampled_out?(policy, canonical)
          reason = "sampling"
        end

        {
          "emit" => reason.nil?,
          "sinks" => sinks,
          "severity" => severity,
          "reason" => reason
        }
      end

      # Evaluate a list of messages, applying the policy budget.
      def apply(policy, messages, now)
        policy = coerce(policy)
        decisions = Array(messages).map { |message| evaluate(policy, message, now) }
        budget = policy.budget
        return decisions unless budget.is_a?(Hash) && budget["max"].is_a?(Integer)

        max = budget["max"]
        emitted = 0
        decisions.map do |decision|
          if decision["emit"]
            if emitted < max
              emitted += 1
              decision
            else
              decision.merge("emit" => false, "reason" => "budget")
            end
          else
            decision
          end
        end
      end

      def coerce(policy)
        return policy if policy.is_a?(Policy)

        from_hash(policy)
      end

      def grammar_error(pointer, message)
        ValidationError.new([
                              Violation.new(pointer: pointer, keyword: "pattern", message: message)
                            ])
      end

      def parse_selector(expression, pointer)
        unless Selector.valid?(expression)
          raise grammar_error(pointer, "invalid policy selector")
        end

        Selector.parse(expression)
      end

      def parse_time(value, pointer)
        Time.iso8601(value)
      rescue ArgumentError, TypeError
        raise ValidationError.new([
                                    Violation.new(pointer: pointer, keyword: "format",
                                                  message: "invalid RFC 3339 timestamp")
                                  ])
      end

      def mostly_specific(rules, candidates, &selector_of)
        winner = nil
        winner_segments = -1
        rules.each do |rule|
          selector = selector_of.call(rule)
          next unless selector.match_any?(candidates)

          count = selector.segment_count
          if winner.nil? || count >= winner_segments
            winner = rule
            winner_segments = count
          end
        end
        winner
      end

      def message_access(message)
        case message
        when Diagnostic then ["diagnostic", message.to_h]
        when LogEvent then ["log_event", message.to_h]
        when Channel then ["channel", message.to_h]
        when Diagnostics then ["diagnostics", message.to_h]
        when Hash
          access = Validator.stringify_keys(message)
          [Dispatch.message_target(access), access]
        else
          [nil, {}]
        end
      end

      def candidates_for(type, message)
        case type
        when "diagnostic"
          [message["code"], message["source"]].compact
        when "log_event"
          channel = message["channel"]
          [channel, channel.is_a?(String) ? channel.split(".").first : nil].compact
        when "channel"
          [message["name"], message["source"]].compact
        else
          []
        end
      end

      def effective_severity(policy, type, message, candidates)
        return nil unless type == "diagnostic"

        original = message["severity"]
        rule = mostly_specific(policy.escalation_rules, candidates) { |entry| entry["selector"] }
        return original if rule.nil?

        candidate = rule["severity"]
        original_index = SEVERITY_ORDER.index(original)
        candidate_index = SEVERITY_ORDER.index(candidate)
        return original if original_index.nil? || candidate_index.nil?

        candidate_index > original_index ? candidate : original
      end

      def filtered?(policy, type, message, severity, candidates)
        rule = mostly_specific(policy.filter_rules, candidates) { |entry| entry.selector }
        return false if rule.nil?

        effective_level =
          case type
          when "diagnostic" then SEVERITY_LEVELS[severity]
          when "log_event", "channel" then message["level"]
          end
        threshold_index = LEVEL_ORDER.index(rule.level)
        effective_index = LEVEL_ORDER.index(effective_level)
        return false if threshold_index.nil? || effective_index.nil?

        threshold_index > effective_index
      end

      def suppressed?(policy, candidates, now)
        now_time = now.is_a?(Time) ? now : parse_time(now, "/now")
        policy.suppression_rules.any? do |entry|
          entry["selector"].match_any?(candidates) && entry["expires"] >= now_time
        end
      end

      def sampled_out?(policy, canonical_message)
        sampling = policy.sampling
        return false unless sampling.is_a?(Hash) && sampling.key?("rate")

        rate = sampling["rate"]
        return false unless rate.is_a?(Numeric)

        digest = Digest::SHA256.hexdigest(Precono.canonical_json(canonical_message))
        value = digest[0, 8].to_i(16)
        !(value / 4_294_967_296.0 < rate)
      end

      def routing_sinks(policy, candidates)
        rule = mostly_specific(policy.routing_rules, candidates) { |entry| entry.selector }
        rule.nil? ? [] : [rule.sink]
      end
    end

    def initialize(
      schema_version: Precono::SCHEMA_VERSION,
      filter: nil, routing: nil, escalations: nil, suppressions: nil,
      sampling: nil, budget: nil
    )
      filter_rules = filter.nil? ? [] : Policy.parse_filter(filter)
      routing_rules = routing.nil? ? [] : Policy.parse_routing(routing)

      escalation_rules =
        if escalations.nil?
          []
        else
          Array(escalations).each_with_index.map do |entry, index|
            entry = Validator.stringify_keys(entry)
            selector = Policy.parse_selector(entry["selector"], "/escalations/#{index}/selector")
            { "selector" => selector, "severity" => entry["severity"] }
          end
        end

      suppression_rules =
        if suppressions.nil?
          []
        else
          Array(suppressions).each_with_index.map do |entry, index|
            entry = Validator.stringify_keys(entry)
            selector = Policy.parse_selector(entry["selector"], "/suppressions/#{index}/selector")
            expires = Policy.parse_time(entry["expires"], "/suppressions/#{index}/expires")
            { "selector" => selector, "expires" => expires }
          end
        end

      super(
        schema_version: DeepFreeze.call(schema_version.to_s),
        filter: DeepFreeze.call(filter),
        routing: DeepFreeze.call(routing),
        escalations: DeepFreeze.call(escalations),
        suppressions: DeepFreeze.call(suppressions),
        sampling: DeepFreeze.call(sampling),
        budget: DeepFreeze.call(budget),
        filter_rules: DeepFreeze.call(filter_rules),
        routing_rules: DeepFreeze.call(routing_rules),
        escalation_rules: DeepFreeze.call(escalation_rules),
        suppression_rules: DeepFreeze.call(suppression_rules)
      )
    end

    def to_h
      out = { "schema_version" => schema_version }
      out["filter"] = filter unless filter.nil?
      out["routing"] = routing unless routing.nil?
      out["escalations"] = escalations unless escalations.nil?
      out["suppressions"] = suppressions unless suppressions.nil?
      out["sampling"] = sampling unless sampling.nil?
      out["budget"] = budget unless budget.nil?
      out
    end

    def evaluate(message, now)
      self.class.evaluate(self, message, now)
    end

    def apply(messages, now)
      self.class.apply(self, messages, now)
    end
  end
end
