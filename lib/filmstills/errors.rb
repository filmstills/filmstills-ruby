# frozen_string_literal: true

module Filmstills
  # Base of every error of this gem.
  class Error < StandardError; end

  # The API could not be reached, or did not answer in time.
  class APIConnectionError < Error; end

  # The clip could not be made, or was not ready in time.
  class ClipError < Error; end

  # The API answered with an error: +code+ is stable and meant for programs, +message+ is for people.
  class APIError < Error
    # HTTP status, such as 404.
    attr_reader :status
    # Stable code, such as "not_found".
    attr_reader :code
    # Depends on the code: field; limit, used and resets_at; films. Keys are symbols.
    attr_reader :details
    # Seconds to wait before another try, when the API said so; nil otherwise.
    attr_reader :retry_after

    def initialize(status, code, message, details = {}, retry_after = nil)
      super(message)
      @status = status
      @code = code
      @details = details
      @retry_after = retry_after
    end

    # Builds the error of the right kind from an answer of the API.
    def self.from_response(status, body, retry_after = nil)
      error = (body.is_a?(Hash) && body[:error].is_a?(Hash)) ? body[:error] : {}
      code = error[:code].is_a?(String) ? error[:code] : "unexpected_response"
      message = error[:message].is_a?(String) ? error[:message] : "The API answered #{status}."
      details = error[:details].is_a?(Hash) ? error[:details] : {}
      kind_for(status, code).new(status, code, message, details, retry_after)
    end

    def self.kind_for(status, code)
      return QuotaExceededError if code == "quota_exceeded"

      case status
      when 401 then AuthenticationError
      when 403 then PermissionDeniedError
      when 404, 410 then NotFoundError
      when 400, 409, 422 then InvalidRequestError
      when 429 then RateLimitError
      when 500.. then ServerError
      else APIError
      end
    end
    private_class_method :kind_for
  end

  # 400, 409 or 422: something in the request is wrong; +details[:field]+ names it when known.
  class InvalidRequestError < APIError; end

  # 401: no API key, or the key is wrong or revoked.
  class AuthenticationError < APIError; end

  # 403: the account may not do this.
  class PermissionDeniedError < APIError; end

  # 404 or 410: there is no such shot, film, clip or folder, or it was removed.
  class NotFoundError < APIError; end

  # 429: too many requests; +retry_after+ says how long to wait.
  class RateLimitError < APIError; end

  # 429 quota_exceeded: the plan's calls, searches, downloads or clips are used up until +details[:resets_at]+.
  class QuotaExceededError < RateLimitError; end

  # 5xx: a problem on our side.
  class ServerError < APIError; end
end
