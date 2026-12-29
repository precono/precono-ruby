# History

## 0.1.0 (2026-12-29)

* Initial release: the Precono Ruby runtime for schema 0.1.0.
* Frozen, Ractor-shareable `Precono::Diagnostic`, `Precono::Location`,
  `Precono::Span`, `Precono::RelatedDiagnostic`, `Precono::Channel`,
  `Precono::LogEvent` and `Precono::Diagnostics` value objects.
* Schema-driven validation (`Precono.validate`), profile lint
  (`Precono.validate_profile`), profile-registry validation
  (`Precono::Registry`), shared enum vocabularies and unknown-field
  preservation via `unmapped`.
