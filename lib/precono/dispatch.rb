# frozen_string_literal: true

module Precono
  # Message-type dispatch rules shared by the stream-envelope validator, the
  # StreamEnvelope model parser and the CLI.
  module Dispatch
    module_function

    # Detect the Precono message target of a JSON object.
    #
    # diagnostics when it carries +diagnostics+; log_event when it carries
    # +channel+ and +timestamp+; diagnostic when it carries +severity+ or both
    # +code+ and +source+; channel when it carries +name+, +level+ and +source+.
    # Returns nil when no target matches.
    def message_target(document)
      return nil unless document.is_a?(Hash)
      return "diagnostics" if document.key?("diagnostics")
      return "log_event" if document.key?("channel") && document.key?("timestamp")
      return "diagnostic" if document.key?("severity") || (document.key?("code") && document.key?("source"))
      return "channel" if document.key?("name") && document.key?("level") && document.key?("source")

      nil
    end

    # Detect a Precono document target, including stream envelopes.
    def document_target(document)
      return nil unless document.is_a?(Hash)

      target = message_target(document)
      return target unless target.nil?
      return "stream_envelope" if document.key?("message")

      nil
    end
  end
end
