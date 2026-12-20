# frozen_string_literal: true

require_relative "filmstills/version"
require_relative "filmstills/api_version"
require_relative "filmstills/errors"
require_relative "filmstills/client"

# Official client of the filmstills API: https://filmstills.io/docs/api
module Filmstills
  # Same as Filmstills::Client.new.
  def self.new(...) = Client.new(...)
end
