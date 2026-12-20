# frozen_string_literal: true

require "json"
require "pathname"
require "stringio"
require "tmpdir"
require "filmstills"
require "minitest/autorun"
require "webmock/minitest"

WebMock.disable_net_connect!
