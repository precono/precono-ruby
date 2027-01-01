//! Magnus binding to the Rust Precono core.

use magnus::{function, prelude::*, Error, Ruby};
use serde_json::{json, Value};

fn parse(ruby: &Ruby, input: &str) -> Result<Value, Error> {
    serde_json::from_str(input)
        .map_err(|error| Error::new(ruby.exception_arg_error(), format!("invalid JSON: {error}")))
}

fn serialise(ruby: &Ruby, value: &Value) -> Result<String, Error> {
    serde_json::to_string(value)
        .map_err(|error| Error::new(ruby.exception_runtime_error(), error.to_string()))
}

fn validate(ruby: &Ruby, target: String, value_json: String) -> Result<String, Error> {
    let value = parse(ruby, &value_json)?;
    serialise(ruby, &json!(precono::validate(&target, &value)))
}

fn validate_profile(ruby: &Ruby, value_json: String) -> Result<String, Error> {
    let value = parse(ruby, &value_json)?;
    serialise(ruby, &json!(precono::validate_profile(&value)))
}

fn validate_with_registry(
    ruby: &Ruby,
    target: String,
    value_json: String,
    profiles_json: String,
    strict: bool,
) -> Result<String, Error> {
    let value = parse(ruby, &value_json)?;
    let profiles_value = parse(ruby, &profiles_json)?;
    let profiles = profiles_value
        .as_array()
        .ok_or_else(|| Error::new(ruby.exception_arg_error(), "profiles must be a JSON array"))?;
    let errors = if strict {
        precono::validate_with_registry_strict(&target, &value, profiles)
    } else {
        precono::validate_with_registry(&target, &value, profiles)
    };
    serialise(ruby, &json!(errors))
}

fn canonical_json(ruby: &Ruby, value_json: String) -> Result<String, Error> {
    let value = parse(ruby, &value_json)?;
    Ok(precono::canonical_json(&value))
}

fn schema_document(ruby: &Ruby, name: String) -> Result<String, Error> {
    let source = precono::embedded_schema_source(&name).ok_or_else(|| {
        Error::new(
            ruby.exception_arg_error(),
            format!("unknown schema target: {name}"),
        )
    })?;
    let value = parse(ruby, source)?;
    serialise(ruby, &value)
}

fn schema_targets() -> Vec<String> {
    precono::EMBEDDED_SCHEMA_TARGETS
        .iter()
        .map(|target| (*target).to_owned())
        .collect()
}

fn enum_values(name: String) -> Vec<String> {
    precono::schema()
        .enum_values(&name)
        .into_iter()
        .map(str::to_owned)
        .collect()
}

fn schema_version() -> String {
    precono::SCHEMA_VERSION.to_owned()
}

#[magnus::init]
fn init(ruby: &Ruby) -> Result<(), Error> {
    // The Rust core is stateless and allocates no Ruby objects across calls;
    // marking the extension Ractor-safe lets validation run in parallel.
    unsafe {
        rb_sys::rb_ext_ractor_safe(true);
    }
    let module = ruby.define_module("Precono")?;
    let native = module.define_module("Native")?;
    native.define_singleton_method("validate", function!(validate, 2))?;
    native.define_singleton_method("validate_profile", function!(validate_profile, 1))?;
    native.define_singleton_method(
        "validate_with_registry",
        function!(validate_with_registry, 4),
    )?;
    native.define_singleton_method("canonical_json", function!(canonical_json, 1))?;
    native.define_singleton_method("schema_document", function!(schema_document, 1))?;
    native.define_singleton_method("schema_targets", function!(schema_targets, 0))?;
    native.define_singleton_method("enum_values", function!(enum_values, 1))?;
    native.define_singleton_method("schema_version", function!(schema_version, 0))?;
    Ok(())
}
