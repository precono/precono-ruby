# History

## 0.3.0 (2027-01-02)

* Align the Ruby runtime version with Precono engine 0.3 using the
  `engine.major.engine.minor.runtime.patch` scheme (runtime patch 0).
* Build the Magnus extension against Precono core 0.3.0.


## 0.1.12 (2027-01-01)

* Build the Magnus extension against Precono core 0.1.9.
* Add Ruby 4.1 native support: CI now tests Ruby 4.1 and the precompiled
  platform gems carry `lib/precono/4.1/precono_native.{so,bundle}` alongside
  Ruby 3.1 through 4.0. The cross-gem images use the Ruby 4.1-capable
  rake-compiler-dock 1.13.0 base with a pinned Rust toolchain.

## 0.1.11 (2027-01-01)

* Publish precompiled native platform gems for Linux (x86_64/aarch64, GNU
  libc and musl), macOS (arm64/x86_64) and Windows (x64/arm64 UCRT), carrying
  the Magnus extension for Ruby 3.1 through 4.0. The loader probes the Ruby
  ABI directory first; the ruby-platform gem stays pure Ruby.

## 0.1.10 (2027-01-01)

* Ship the ruby-platform gem without an install-time native build, restoring
  the stdlib-only pure-Ruby implementation for source installs so platforms
  without cargo, make, or Ruby headers (such as minimal Alpine images) install
  without failure. The Magnus extension remains available for local
  `rake compile` builds and native platform gems.

## 0.1.9 (2027-01-01)

* Select the matching GNU Rust target automatically on MinGW Ruby installs,
  installing the rustup target when missing, so Windows `gem install` works
  with the default MSVC Rust toolchain as well as the GNU toolchain.

## 0.1.8 (2027-01-01)

* Back validation, profile/registry checks and RFC 8785 canonical JSON with the
  Magnus native extension (`ext/precono_native`, built from the Rust
  `precono` crate); keep the pure-Ruby engine as a fallback and mark the
  extension Ractor-safe.

## 0.1.7 (2026-12-31)

* Embed the Precono schema documents in the gem so `require "precono"` never
  reads files at load time.

## 0.1.6 (2026-12-30)

* Add `Precono.from_sarif` for SARIF 2.1.0 ingestion.

## 0.1.5 (2026-12-30)

* Wave-3 runtime contract: federation helpers, fix applier, agent context,
  schema migration from 0.1/0.2 and CI-native outputs.
* YARD API documentation job, supply-chain hardening and property fuzz
  invariants.

## 0.1.4 (2026-12-30)

* Implement Precono schema 0.3.0.
* CLI `schema` and `version` commands, envelope-first document dispatch,
  `SECURITY.md` and fuzz smoke tests.
* RFC 8785 double semantics for integers beyond 2^53; include
  `precono-schema/manifest.json` in the gem.

## 0.1.3 (2026-12-29)

* Add JSONL stream helpers and the `precono` CLI (`validate`, `canonicalize`).
* Validate `Location` extension fields.

## 0.1.2 (2026-12-29)

* Implement schema 0.2: abstract `Location`, JSON-LD keywords and canonical
  JSON.
* Package the gem on CI and attach it to the GitHub release.

## 0.1.1 (2026-12-29)

* Support Ruby 3.1 with a `Data.define` shim.
* Add the trusted-publishing release workflow and Rake release task.

## 0.1.0 (2026-12-29)

* Initial release: the Precono Ruby runtime for schema 0.1.0.
* Frozen, Ractor-shareable `Precono::Diagnostic`, `Precono::Location`,
  `Precono::Span`, `Precono::RelatedDiagnostic`, `Precono::Channel`,
  `Precono::LogEvent` and `Precono::Diagnostics` value objects.
* Schema-driven validation (`Precono.validate`), profile lint
  (`Precono.validate_profile`), profile-registry validation
  (`Precono::Registry`), shared enum vocabularies and unknown-field
  preservation via `unmapped`.
