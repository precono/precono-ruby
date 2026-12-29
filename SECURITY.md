# Security Policy

## Supported versions

The latest released Precono Ruby runtime (0.1.x) and the current `main` branch
are supported with security fixes.

## Reporting a vulnerability

Please report vulnerabilities privately through GitHub private vulnerability
reporting:

https://github.com/precono/precono-ruby/security/advisories/new

Do not open a public issue for security problems. Reports are acknowledged as
soon as possible.

## Scope

The Precono Ruby runtime covers:

- JSON / JSONL parsing and model deserialization (`Diagnostic`, `Location`,
  `Channel`, `LogEvent`, `Diagnostics`, `StreamEnvelope`),
- schema-driven validation and profile / registry validation,
- canonical JSON, content keys, policy evaluation, projections and stream
  helpers,
- the `precono` command-line interface.

## Threat model

- Messages, profiles, registries, policies and streams are untrusted JSON data.
  Validation and parsing never execute code and never make network requests.
- The gem is stdlib-only and performs no dynamic code loading.
- Reports showing unexpected exceptions, hangs or unbounded resource
  consumption on crafted input are in scope.
- The library is a pure data model and validator: it does not perform
  authentication, authorization or network transport.
