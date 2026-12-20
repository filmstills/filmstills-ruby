# frozen_string_literal: true

# Generates sig/filmstills/types.rbs and lib/filmstills/api_version.rb from openapi.json.
#
# ruby scripts/generate.rb            rewrite the files
# ruby scripts/generate.rb --check    fail when they are out of date
# ruby scripts/generate.rb --fetch    download the live API description first

require "json"
require "net/http"

ROOT = File.expand_path("..", __dir__)
SPEC = File.join(ROOT, "openapi.json")
SPEC_URL = "https://filmstills.io/docs/api/openapi.json"

if ARGV.include?("--fetch")
  response = Net::HTTP.get_response(URI(SPEC_URL), "User-Agent" => "filmstills-ruby-codegen")
  raise "#{SPEC_URL} answered #{response.code}" unless response.is_a?(Net::HTTPSuccess)

  File.write(SPEC, JSON.pretty_generate(JSON.parse(response.body)) + "\n")
end

spec = JSON.parse(File.read(SPEC))

def snake(name) = name.gsub(/(?<=[a-z0-9])([A-Z])/, '_\1').downcase

def comment(text, pad)
  return "" if text.nil? || text.empty?

  text.lines.map { |line| "#{pad}# #{line.chomp}\n" }.join
end

def literal(value) = value.is_a?(String) ? value.dump : value.to_s

# The type of a field of an answer. The API may add enum values at any time, so an enum stays String.
def type(schema, pad)
  return "Filmstills::#{snake(schema["$ref"].split("/").last)}" if schema["$ref"]
  if schema["anyOf"]
    items = schema["anyOf"].reject { |item| item["type"] == "null" }
    text = items.map { |item| type(item, pad) }.join(" | ")
    text = "(#{text})" if items.size > 1
    return (items.size < schema["anyOf"].size) ? "#{text}?" : text
  end

  kinds = Array(schema["type"])
  nullable = kinds.delete("null")
  text = kinds.map { |kind| one(kind, schema, pad) }.uniq
  text = (text.size == 1) ? text.first : "(#{text.join(" | ")})"
  nullable ? "#{text}?" : text
end

def one(kind, schema, pad)
  case kind
  when "array" then "Array[#{type(schema["items"], pad)}]"
  when "object" then schema["properties"] ? record(schema, pad) : "Hash[Symbol, untyped]"
  when "integer" then "Integer"
  when "number" then "Numeric" # JSON gives 2984 for 2984.0
  when "boolean" then "bool"
  when "string" then "String"
  else raise "unknown type #{kind}"
  end
end

def record(schema, pad)
  inner = "#{pad}  "
  required = schema.fetch("required", [])
  fields = schema["properties"].map do |name, value|
    optional = required.include?(name) ? "" : "?"
    "#{comment(value["description"], inner)}#{inner}#{optional}#{name}: #{type(value, inner)}"
  end
  "{\n#{fields.join(",\n")}\n#{pad}}"
end

# The values a parameter takes: our name for the type -> its values. Parameters of the same meaning share a name.
ENUM_NAMES = {"shot" => "shot_size", "format" => "clip_format", "sort" => "film_sort", "w" => "image_width"}.freeze

enums = {}
parameters = spec["paths"].values.flat_map { |methods| methods.values }.flat_map do |operation|
  query = operation.fetch("parameters", []).map { |parameter| [parameter["name"], parameter["schema"]] }
  body = operation.dig("requestBody", "content")&.values&.flat_map { |content| content.dig("schema", "properties").to_a } || []
  query + body
end
parameters.each do |name, schema|
  next unless schema["enum"]

  alias_name = ENUM_NAMES.fetch(name, name)
  values = schema["enum"]
  if enums.key?(alias_name) && enums[alias_name] != values
    raise "#{name} has other values in another operation: give it a name in ENUM_NAMES"
  end

  enums[alias_name] = values
end

parts = [
  "# Types of the filmstills API #{spec["info"]["version"]}. Generated from openapi.json by scripts/generate.rb: do not edit.\n",
  "module Filmstills\n",
  "  # Values of the parameters.\n",
  *enums.sort.map { |name, values| "  type #{name} = #{values.map { |value| literal(value) }.join(" | ")}\n" },
  *spec["components"]["schemas"].except("Error").map do |name, schema|
    "\n#{comment(schema["description"], "  ")}  type #{snake(name)} = #{record(schema, "  ")}\n"
  end,
  "end\n"
]

files = {
  File.join(ROOT, "sig/filmstills/types.rbs") => parts.join,
  File.join(ROOT, "lib/filmstills/api_version.rb") => <<~RUBY
    # frozen_string_literal: true

    # Generated from openapi.json by scripts/generate.rb: do not edit.
    module Filmstills
      # The version of the API this client was made for.
      API_VERSION = #{spec["info"]["version"].dump}
    end
  RUBY
}

files.each do |path, text|
  next if File.exist?(path) && File.read(path) == text

  if ARGV.include?("--check")
    warn "#{path.delete_prefix("#{ROOT}/")} is out of date: run ruby scripts/generate.rb"
    exit 1
  end
  File.write(path, text)
  puts "wrote #{path.delete_prefix("#{ROOT}/")}"
end
