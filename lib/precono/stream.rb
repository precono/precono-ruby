# frozen_string_literal: true

require "time"

module Precono
  # Stream helpers: encode/decode JSONL stream envelopes and discover sinks
  # and correlation ids from the environment.
  module Stream
    module_function

    # Encode messages as LF-terminated canonical JSONL stream envelopes.
    def encode(messages, process: nil, correlation_id: nil, timestamp: nil, start_seq: 0)
      list = Array(messages)
      stamp = timestamp.nil? ? Time.now.utc.iso8601 : timestamp
      normalized_process = process.nil? ? nil : Validator.stringify_keys(process)

      list.each_with_index.map do |message, index|
        envelope = StreamEnvelope.new(
          schema_version: Precono::SCHEMA_VERSION,
          seq: start_seq + index,
          timestamp: stamp,
          correlation_id: correlation_id,
          process: normalized_process,
          message: normalize_message(message)
        )
        "#{Precono.canonical_json(envelope.to_h)}\n"
      end.join
    end

    # Decode JSONL stream envelopes; blank lines are ignored and each line is
    # validated and parsed into a StreamEnvelope.
    def decode(jsonl)
      Jsonl.decode(jsonl) { |line| StreamEnvelope.from_json(line) }
    end

    # The configured sink URI from the environment.
    def sink_from_env(env)
      env ||= {}
      endpoint = env["PRECONO_ENDPOINT"]
      return endpoint if present_string?(endpoint)

      sink = env["PRECONO_SINK"]
      return sink if present_string?(sink)

      "jsonl://stdout"
    end

    # The configured correlation id from the environment, or the W3C
    # traceparent trace-id when present.
    def correlation_id_from_env(env)
      env ||= {}
      value = env["PRECONO_CORRELATION_ID"]
      return value if present_string?(value)

      traceparent = env["TRACEPARENT"]
      return nil unless traceparent.is_a?(String)

      match = /\A00-([0-9a-f]{32})-[0-9a-f]{16}-[0-9a-f]{2}\z/.match(traceparent)
      match && match[1]
    end

    def present_string?(value)
      value.is_a?(String) && !value.empty?
    end

    def normalize_message(message)
      case message
      when Diagnostic, Diagnostics, Channel, LogEvent then message
      when Hash
        input = Validator.stringify_keys(message)
        case Dispatch.message_target(input)
        when "diagnostic" then Diagnostic.from_hash(input)
        when "diagnostics" then Diagnostics.from_hash(input)
        when "log_event" then LogEvent.from_hash(input)
        when "channel" then Channel.from_hash(input)
        else input
        end
      else
        message
      end
    end
  end
end
