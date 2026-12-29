# frozen_string_literal: true

module Precono
  # Sink-aware classification redaction. Values classified above a sink's
  # maximum label are replaced with "[redacted]"; messages above the maximum
  # can be restricted (dropped) before reaching the sink.
  module Redaction
    REDACTED = "[redacted]"

    module_function

    # Return a copy of a message (Diagnostic, LogEvent, Channel, Diagnostics or
    # JSON hash) with payload values classified above +max_classification+
    # replaced by "[redacted]".
    #
    # A value's effective classification is the most restrictive of the
    # message's own classification and the declared classification of the
    # extension attribute (from +extensions+, keyed by "<profile>.<attribute>",
    # values either a label or a declaration hash).
    def redact(value, max_classification:, extensions: {}, channels: [])
      max = normalize_max(max_classification)
      extension_labels = extension_label_map(extensions)
      channel_labels = channel_label_map(channels)

      case value
      when Diagnostic
        redact_diagnostic(value, max, extension_labels)
      when LogEvent
        redact_log_event(value, max, extension_labels, channel_labels)
      when Channel
        redact_channel(value, max)
      when Diagnostics
        Diagnostics.new(
          diagnostics: value.diagnostics.map { |item| redact_diagnostic(item, max, extension_labels) },
          provenance: value.provenance,
          jsonld_context: value.jsonld_context,
          jsonld_type: value.jsonld_type,
          jsonld_id: value.jsonld_id,
          unmapped: value.unmapped
        )
      when Hash
        redact_hash(value, max, extension_labels, channel_labels)
      else
        value
      end
    end

    # Drop messages whose effective classification exceeds +max_classification+.
    def restrict_for_sink(messages, max_classification:, extensions: {}, channels: [])
      max = normalize_max(max_classification)
      extension_labels = extension_label_map(extensions)

      allowed = lambda do |message|
        !Classification.exceeds?(message_classification(message, channels: channels), max)
      end

      case messages
      when Diagnostics
        Diagnostics.new(
          diagnostics: messages.diagnostics.select { |item| allowed.call(item) }.map { |item| redact_diagnostic(item, max, extension_labels) },
          provenance: messages.provenance,
          jsonld_context: messages.jsonld_context,
          jsonld_type: messages.jsonld_type,
          jsonld_id: messages.jsonld_id,
          unmapped: messages.unmapped
        )
      when Array
        messages.select { |item| allowed.call(item) }
      else
        allowed.call(messages) ? messages : []
      end
    end

    # Whether a sink with maximum label +max_classification+ may receive the
    # message (effective message classification does not exceed the maximum).
    def sink_allows?(max_classification, message, extensions: {}, channels: [])
      max = normalize_max(max_classification)
      label = message_classification(message, extensions: extensions, channels: channels)
      !Classification.exceeds?(label, max)
    end

    # The effective classification of a message itself: most restrictive of
    # its own classification and (for a LogEvent) its declared channel
    # classification.
    def message_classification(message, extensions: {}, channels: [])
      channel_labels = channel_label_map(channels)
      case message
      when Diagnostic, Channel
        message.classification
      when LogEvent
        Classification.most_restrictive(message.classification, channel_labels[message.channel])
      when Hash
        input = Validator.stringify_keys(message)
        own = input["classification"]
        if input.key?("channel") && input.key?("timestamp")
          Classification.most_restrictive(own, channel_labels[input["channel"]])
        else
          own
        end
      else
        nil
      end
    end

    # ---- implementation ----------------------------------------------------

    def normalize_max(label)
      return nil if label.nil?

      unless Classification::RANK.key?(label.to_s)
        raise ArgumentError, "unknown classification label: #{label.inspect}"
      end

      label.to_s
    end

    def extension_label_map(extensions)
      map = {}
      (extensions || {}).each do |key, declaration|
        label = Classification.label_of(declaration)
        map[key.to_s] = label unless label.nil?
      end
      map
    end

    def channel_label_map(channels)
      map = {}
      Array(channels).each do |channel|
        next unless channel.is_a?(Hash)

        name = channel["name"] || channel[:name]
        label = Classification.label_of(channel)
        map[name] = label if name && label
      end
      map
    end

    def redact_diagnostic(diagnostic, max, extension_labels)
      message_label = diagnostic.classification
      over_message = Classification.exceeds?(message_label, max)

      attributes = diagnostic.to_h
      if over_message
        attributes["message"] = REDACTED
        attributes["notes"] = attributes["notes"].map { REDACTED } if attributes["notes"]
        if attributes["location"].is_a?(Hash) && attributes["location"].key?("context")
          attributes["location"] = attributes["location"].merge("context" => REDACTED)
        end
      end

      if attributes["metadata"].is_a?(Hash)
        attributes["metadata"] = redact_map(attributes["metadata"], message_label, max, extension_labels)
      end
      if attributes["location"].is_a?(Hash)
        redacted_location = redact_map(
          attributes["location"], message_label, max, extension_labels,
          skip_keys: %w[artifact range pointer pointer_scheme symbol context @context @type @id unmapped]
        )
        attributes["location"] = redacted_location
      end
      Diagnostic.from_hash(attributes)
    end

    def redact_log_event(event, max, extension_labels, channel_labels)
      message_label = Classification.most_restrictive(event.classification, channel_labels[event.channel])
      over_message = Classification.exceeds?(message_label, max)

      attributes = event.to_h
      if over_message
        attributes["message"] = REDACTED if attributes.key?("message")
      end
      if attributes["attributes"].is_a?(Hash)
        attributes["attributes"] = redact_map(
          attributes["attributes"], message_label, max, extension_labels
        )
      end
      LogEvent.from_hash(attributes)
    end

    def redact_channel(channel, max)
      over = Classification.exceeds?(channel.classification, max)
      return channel unless over

      attributes = channel.to_h
      attributes["description"] = REDACTED if attributes.key?("description")
      Channel.from_hash(attributes)
    end

    def redact_hash(value, max, extension_labels, channel_labels)
      input = Validator.stringify_keys(value)
      target = Dispatch.message_target(input)
      case target
      when "diagnostic" then redact_diagnostic(Diagnostic.from_hash(input), max, extension_labels).to_h
      when "log_event" then redact_log_event(LogEvent.from_hash(input), max, extension_labels, channel_labels).to_h
      when "channel" then redact_channel(Channel.from_hash(input), max).to_h
      when "diagnostics"
        collection = Diagnostics.from_hash(input)
        Diagnostics.new(
          diagnostics: collection.diagnostics.map { |d| redact_diagnostic(d, max, extension_labels) },
          provenance: collection.provenance,
          jsonld_context: collection.jsonld_context,
          jsonld_type: collection.jsonld_type,
          jsonld_id: collection.jsonld_id,
          unmapped: collection.unmapped
        ).to_h
      else
        input
      end
    end

    def redact_map(map, message_label, max, extension_labels, skip_keys: [])
      map.each_with_object({}) do |(key, item), out|
        if skip_keys.include?(key)
          out[key] = item
          next
        end

        effective =
          if extension_labels.key?(key)
            Classification.most_restrictive(message_label, extension_labels[key])
          else
            message_label
          end
        out[key] = Classification.exceeds?(effective, max) ? REDACTED : item
      end
    end
  end
end
