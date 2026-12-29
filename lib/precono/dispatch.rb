# frozen_string_literal: true

module Precono
  # Message-type dispatch rules shared by the stream-envelope validator, the
  # StreamEnvelope model parser and the CLI.
  module Dispatch
    module_function

    POLICY_KEYS = %w[filter routing escalations suppressions sampling budget].freeze
    ENVELOPE_EXCLUDED_KEYS = %w[diagnostics code severity name level source].freeze

    # Detect the Precono message target of a JSON object, in precedence order:
    # diagnostics when it carries +diagnostics+; diagnostic when it carries
    # +severity+ or +code+; log_event when it carries +channel+ or +timestamp+;
    # channel when it carries +name+ or both +level+ and +source+. Returns nil
    # when no target matches.
    def message_target(document)
      return nil unless document.is_a?(Hash)
      return "diagnostics" if document.key?("diagnostics")
      return "diagnostic" if document.key?("severity") || document.key?("code")
      return "log_event" if document.key?("channel") || document.key?("timestamp")
      return "channel" if document.key?("name") || (document.key?("level") && document.key?("source"))

      nil
    end

    # Detect a Precono document target: a stream envelope (+message+ object
    # without message-target discriminator keys, checked first because an
    # envelope may carry +timestamp+), else the message target, else provenance
    # (+tool+ or +input_digest+), else policy (any policy key). Returns nil
    # when no target matches.
    def document_target(document)
      return nil unless document.is_a?(Hash)

      if document["message"].is_a?(Hash) &&
         ENVELOPE_EXCLUDED_KEYS.none? { |key| document.key?(key) }
        return "stream_envelope"
      end

      target = message_target(document)
      return target unless target.nil?
      return "provenance" if document.key?("tool") || document.key?("input_digest")
      return "policy" if POLICY_KEYS.any? { |key| document.key?(key) }

      nil
    end
  end
end
