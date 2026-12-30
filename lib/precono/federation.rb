# frozen_string_literal: true

module Precono
  # Federation helpers: schema-version negotiation between peers and trust
  # status of signed profile fragments against pinned digests.
  module Federation
    module_function

    VERSION_PATTERN = /\A([0-9]+)\.([0-9]+)\.([0-9]+)\z/.freeze

    # Highest common <major>.<minor> between the offered and supported schema
    # version arrays, compared numerically, or nil when no version overlaps.
    def negotiate_schema(offered, supported)
      common = minor_pairs(offered) & minor_pairs(supported)
      return nil if common.empty?

      major, minor = common.max
      "#{major}.#{minor}"
    end

    # Trust status of a profile fragment against pinned digests and a revoked
    # key list. Precedence: unsigned, revoked, unknown_key, digest_mismatch,
    # trusted.
    def profile_trust(profile, trusted_keys, revoked_keyids)
      input = profile.is_a?(Hash) ? Validator.stringify_keys(profile) : {}
      signature = input["signature"]
      return "unsigned" unless signature.is_a?(Hash)

      signature = Validator.stringify_keys(signature)
      keyid = signature["keyid"]
      return "revoked" if Array(revoked_keyids).include?(keyid)

      keys = trusted_keys.is_a?(Hash) ? Validator.stringify_keys(trusted_keys) : {}
      return "unknown_key" unless keys.key?(keyid)

      expected = keys[keyid]
      return "digest_mismatch" unless expected.is_a?(String) &&
                                       expected.downcase == Derived.profile_digest(profile).downcase

      "trusted"
    end

    # Distinct [major, minor] integer pairs from valid SemVer-like strings.
    def minor_pairs(versions)
      Array(versions).filter_map do |version|
        next unless version.is_a?(String)

        match = VERSION_PATTERN.match(version)
        next unless match

        [match[1].to_i, match[2].to_i]
      end.uniq
    end
  end
end
