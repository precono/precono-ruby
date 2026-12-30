# frozen_string_literal: true

module Precono
  # CI-native projections of diagnostics: GitHub Actions annotations, JUnit
  # XML, Checkstyle XML and Code Climate JSON issues.
  module CIOutputs
    module_function

    XML_ESCAPES = {
      "&" => "&amp;",
      "<" => "&lt;",
      ">" => "&gt;",
      '"' => "&quot;",
      "'" => "&apos;"
    }.freeze

    # ---- GitHub Actions annotations ----------------------------------------

    def to_github_annotations(diagnostics)
      Projections.diagnostic_list(diagnostics).map { |diagnostic| github_line(diagnostic) }.join
    end

    def github_line(diagnostic)
      command =
        case diagnostic.severity
        when "error" then "error"
        when "warning" then "warning"
        else "notice"
        end

      props = []
      location = diagnostic.location
      if location
        props << ["file", escape_property(location.artifact)] unless location.artifact.nil?
        position = location.range && location.range.start
        if position
          props << ["line", position.line] if position.line.is_a?(Integer)
          props << ["col", position.column] if position.column.is_a?(Integer)
        end
      end
      props << ["title", escape_property(diagnostic.code)]

      rendered_props = props.map { |key, value| "#{key}=#{value}" }.join(",")
      "::#{command} #{rendered_props}::#{escape_message(diagnostic.message)}\n"
    end

    def escape_message(text)
      text.to_s.gsub("%", "%25").gsub("\r", "%0D").gsub("\n", "%0A")
    end

    def escape_property(text)
      escape_message(text).gsub(":", "%3A").gsub(",", "%2C")
    end

    # ---- JUnit XML ---------------------------------------------------------

    def to_junit(diagnostics)
      list = Projections.diagnostic_list(diagnostics)
      failures = list.count { |diagnostic| diagnostic.severity == "error" }
      skipped = list.length - failures
      lines = [
        %(<testsuite name="precono" tests="#{list.length}" failures="#{failures}" skipped="#{skipped}">)
      ]

      list.each do |diagnostic|
        artifact = junit_classname(diagnostic)
        lines << %(  <testcase classname="#{xml_escape(artifact)}" name="#{xml_escape(diagnostic.code)}">)
        if diagnostic.severity == "error"
          lines << %(    <failure message="#{xml_escape(diagnostic.message)}" type="#{xml_escape(diagnostic.severity)}">#{xml_escape(junit_location(diagnostic))}</failure>)
        else
          lines << %(    <skipped message="#{xml_escape(diagnostic.message)}"/>)
        end
        lines << "  </testcase>"
      end

      lines << "</testsuite>"
      "#{lines.join("\n")}\n"
    end

    def junit_classname(diagnostic)
      location = diagnostic.location
      artifact = location && location.artifact
      artifact.nil? ? "precono" : artifact
    end

    def junit_location(diagnostic)
      location = diagnostic.location
      return "" unless location

      pieces = []
      pieces << location.artifact unless location.artifact.nil?
      position = location.range && location.range.start
      if position && position.line.is_a?(Integer)
        pieces << position.line.to_s
        pieces << position.column.to_s if position.column.is_a?(Integer)
      end
      pieces.join(":")
    end

    # ---- Checkstyle XML ----------------------------------------------------

    def to_checkstyle(diagnostics)
      lines = [
        '<?xml version="1.0" encoding="utf-8"?>',
        '<checkstyle version="4.3">'
      ]

      Projections.diagnostic_list(diagnostics).each do |diagnostic|
        location = diagnostic.location
        artifact = location && location.artifact
        lines << %(  <file name="#{xml_escape(artifact.nil? ? "" : artifact)}">)

        attributes = []
        position = location && location.range && location.range.start
        if position
          attributes << %(line="#{position.line}") if position.line.is_a?(Integer)
          attributes << %(column="#{position.column}") if position.column.is_a?(Integer)
        end
        attributes << %(severity="#{xml_escape(diagnostic.severity)}")
        attributes << %(message="#{xml_escape(diagnostic.message)}")
        attributes << %(source="#{xml_escape("precono.#{diagnostic.code}")}")
        lines << "    <error #{attributes.join(' ')} />"
        lines << "  </file>"
      end

      lines << "</checkstyle>"
      "#{lines.join("\n")}\n"
    end

    # ---- Code Climate JSON -------------------------------------------------

    def to_codeclimate(diagnostics)
      issues = Projections.diagnostic_list(diagnostics).map do |diagnostic|
        location = diagnostic.location
        artifact = location && location.artifact
        position = location && location.range && location.range.start
        line = position && position.line.is_a?(Integer) ? position.line : 1
        {
          "type" => "issue",
          "check_name" => diagnostic.code,
          "description" => diagnostic.message,
          "categories" => diagnostic.severity == "error" ? ["Bug"] : ["Style"],
          "severity" => codeclimate_severity(diagnostic.severity),
          "location" => {
            "path" => artifact.nil? ? "" : artifact,
            "lines" => { "begin" => line, "end" => line }
          },
          "fingerprint" => Derived.content_key(diagnostic)
        }
      end
      "#{Precono.canonical_json(issues)}\n"
    end

    def codeclimate_severity(severity)
      case severity
      when "error" then "major"
      when "warning" then "minor"
      else "info"
      end
    end

    def xml_escape(text)
      text.to_s.gsub(/[&<>"']/, XML_ESCAPES)
    end
  end
end
