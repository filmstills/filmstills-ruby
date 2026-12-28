# frozen_string_literal: true

require "test_helper"

class ClientTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  SPEC = JSON.parse(File.read(File.join(ROOT, "openapi.json")))
  SHOT = "1RNJ47E65GH2BH8VGS9ZM5H3BV"
  FILTERS = {
    shot: "wide", light: "low_key", color: %w[teal orange], faces: "1", aspect: "2.39", kind: "film",
    decade: "1980", film: "alien-1979", limit: 5
  }.freeze

  # operationId -> how to call it with every argument it has.
  CALLS = {
    "search" => [:search, ["neon rain"], {**FILTERS, actor: "sigourney-weaver", cursor: "c"}],
    "searchByImage" => [:search_by_image, [], {url: "https://example.com/a.jpg", **FILTERS}],
    "lines" => [:lines, ["you are special"], {film: "alien-1979", limit: 5, cursor: "c"}],
    "similar" => [:similar, [SHOT], FILTERS],
    "frame" => [:frame, [SHOT], {faces: true, names: true}],
    "image" => [:image, [SHOT], {width: 1280}],
    "orderClip" => [:order_clip, [SHOT], {format: "gif", time: 1.5, end: 3.0}],
    "clip" => [:clip, ["clp_1"], {}],
    "films" => [:films, [], {letter: "#", decade: 1980, kind: "film", sort: "year", limit: 5, cursor: "c"}],
    "film" => [:film, ["alien-1979"], {}],
    "filmFrames" => [:film_frames, ["alien-1979"], {actor: "sigourney-weaver", limit: 5, cursor: "c"}],
    "saved" => [:saved, [], {folder: 12, limit: 5, cursor: "c"}],
    "save" => [:save, [SHOT], {folders: [12]}],
    "unsave" => [:unsave, [SHOT], {}],
    "folders" => [:folders, [], {}],
    "createFolder" => [:create_folder, ["Neon"], {}],
    "renameFolder" => [:rename_folder, [12, "Neon"], {}],
    "deleteFolder" => [:delete_folder, [12], {}],
    "addToFolder" => [:add_to_folder, [12, SHOT], {}],
    "removeFromFolder" => [:remove_from_folder, [12, SHOT], {}],
    "limits" => [:limits, [], {}]
  }.freeze

  OPERATIONS = SPEC["paths"].flat_map do |path, methods|
    methods.except("parameters").map do |method, operation|
      [operation["operationId"], [method.upcase, path, operation]]
    end
  end.to_h.freeze

  def setup
    @requests = []
    @waits = []
    ENV.delete("FILMSTILLS_API_KEY")
  end

  def teardown
    ENV.delete("FILMSTILLS_API_KEY")
  end

  # Plays the API: gives the prepared answers in turn (the last one again and again) and keeps the requests.
  # An answer is a hash for to_return, or an exception class to raise.
  def api(*answers)
    answers = [json({data: [], clip: {}})] if answers.empty?
    stub_request(:any, /.*/).to_return do |request|
      @requests << request
      answer = (answers.size > 1) ? answers.shift : answers.first
      raise answer if answer.is_a?(Class) || answer.is_a?(Exception)

      answer
    end
  end

  def json(body, status: 200, headers: {})
    {status: status, body: JSON.generate(body), headers: {"Content-Type" => "application/json", **headers}}
  end

  def error(status, code, retry_after = nil, **details)
    headers = retry_after ? {"Retry-After" => retry_after.to_s} : {}
    json({error: {code: code, message: "Sorry.", details: details}}, status: status, headers: headers)
  end

  # A client that keeps its waits instead of waiting.
  def client(api_key = "fs_test", **options)
    client = Filmstills::Client.new(api_key: api_key, **options)
    waits = @waits
    client.define_singleton_method(:sleep) { |seconds| waits << seconds }
    client
  end

  def query(request) = URI.decode_www_form(request.uri.query.to_s).to_h

  def test_every_operation_of_the_api_has_a_method
    assert_equal OPERATIONS.keys.sort, CALLS.keys.sort
  end

  def test_requests_match_the_api_description
    CALLS.each do |operation_id, (name, args, kwargs)|
      method, path, operation = OPERATIONS.fetch(operation_id)
      @requests.clear
      api
      client.public_send(name, *args, **kwargs)

      request = @requests.first
      assert_equal method.downcase.to_sym, request.method, operation_id
      assert_match(/\A#{"/api/v1" + path.gsub(/\{\w+\}/, "[^/]+")}\z/, request.uri.path, operation_id)
      assert_equal "Bearer fs_test", request.headers["Authorization"]
      assert_equal "filmstills-ruby/#{Filmstills::VERSION}", request.headers["User-Agent"]
      # Every parameter the API has is sent, and nothing else: a new one in openapi.json fails here.
      expected = operation.fetch("parameters", []).select { |p| p["in"] == "query" }.map { |p| p["name"] }
      assert_equal expected.sort, query(request).keys.sort, operation_id
      content = operation.dig("requestBody", "content") || {}
      body = request.body.to_s.empty? ? [] : JSON.parse(request.body).keys
      assert_equal (content.dig("application/json", "schema", "properties") || {}).keys.sort, body.sort, operation_id
      # The call above uses every argument the method has.
      parameters = Filmstills::Client.instance_method(name).parameters
      keywords = parameters.filter_map { |kind, name| name if kind == :key }
      assert_equal [], keywords - kwargs.keys, operation_id
    end
  end

  def test_filters_are_sent_as_the_api_wants_them
    api
    client.search("neon", color: %w[teal orange], decade: "1980")
    assert_equal({"q" => "neon", "color" => "teal,orange", "decade" => "1980"}, query(@requests.first))
  end

  def test_generated_files_are_up_to_date
    assert system(RbConfig.ruby, File.join(ROOT, "scripts/generate.rb"), "--check"), "run ruby scripts/generate.rb"
  end

  def test_answers_are_unwrapped
    api(json({clip: {id: "clp_1"}, data: [{id: 12}]}))
    assert_equal({id: "clp_1"}, client.clip("clp_1"))
    assert_equal({id: "clp_1"}, client.order_clip(SHOT))
    assert_equal [{id: 12}], client.folders
  end

  def test_limits
    content = OPERATIONS.fetch("limits").last.dig("responses", "200", "content", "application/json")
    api(json(content["example"]))
    limits = client.limits
    assert_equal JSON.parse(JSON.generate(content["example"]), symbolize_names: true), limits
    assert_nil limits[:limits][:searches][:limit], "no limit is not the same as 0"
    assert_equal 1920, limits[:limits][:downloads][:max_width]
  end

  def test_a_line_without_a_clean_shot
    frame = {
      id: "N0SH0T00000000120000012345", placeholder: true, time: 123.45, timecode: "00:02:03", episode: nil,
      width: 480, height: 200, aspect: 2.4, shot: "unknown", light: "unknown", colors: nil, faces: 0,
      has_preview: false, url: "https://filmstills.io/films/alien-1979",
      thumbnail_url: "https://filmstills.io/no-shot/123.5/125.0", preview_url: nil, shot_seconds: nil,
      clip_seconds: nil, film: nil
    }
    real = frame.except(:placeholder).merge(id: SHOT, shot: "wide")
    data = [{text: "In space", frame: frame}, {text: "In space", frame: real}]
    api(json({data: data, next_cursor: nil}))
    lines = client.lines("in space")
    assert_equal data, lines[:data]
    assert_equal [SHOT], lines[:data].reject { |line| line[:frame][:placeholder] }.map { |line| line[:frame][:id] }
    assert_equal SPEC.dig("components", "schemas", "Shot", "properties").keys.map(&:to_sym).sort, frame.keys.sort
  end

  def test_unknown_is_only_in_answers
    rbs = File.read(File.join(ROOT, "sig/filmstills/types.rbs"))
    %w[shot light].each do |field|
      assert_includes SPEC.dig("components", "schemas", "Shot", "properties", field, "enum"), "unknown"
    end
    refute_match(/type (shot_size|light) = .*"unknown"/, rbs)
  end

  def test_image_file_is_uploaded
    Dir.mktmpdir do |dir|
      path = File.join(dir, "a.jpg")
      File.binwrite(path, "JPEG!")
      [path, Pathname(path), StringIO.new("JPEG!"), File.open(path, "rb")].each do |image|
        @requests.clear
        api
        client.search_by_image(image, shot: "wide", color: %w[teal orange], limit: 3)
        request = @requests.first
        assert request.headers["Content-Type"].start_with?("multipart/form-data")
        assert_includes request.body, 'name="image"'
        assert_includes request.body, "JPEG!"
        assert_includes request.body, 'name="shot"'
        assert_includes request.body, "teal,orange"
        refute_includes request.body, 'name="light"'
      ensure
        image.close if image.is_a?(File)
      end
    end
  end

  def test_image_or_url_but_not_both
    api
    assert_raises(ArgumentError) { client.search_by_image }
    assert_raises(ArgumentError) { client.search_by_image(StringIO.new("x"), url: "https://example.com/a.jpg") }
  end

  def test_an_uploaded_image_is_sent_again_on_a_retry
    api(error(429, "too_many_at_once", 0), json({data: []}))
    client.search_by_image(StringIO.new("JPEG!"))
    assert_equal 2, @requests.size
    assert_includes @requests.last.body, "JPEG!"
  end

  def test_empty_folder_list_is_sent_and_no_list_is_not
    api
    client.save(SHOT, folders: [])
    client.save(SHOT)
    assert_equal [{"folders" => []}, {}], @requests.map { |request| JSON.parse(request.body) }
  end

  def test_ids_stay_in_their_place
    api
    client.film("../saved?x=1")
    # WebMock shows %3D as "=", which is harmless in a path; "/" and "?" stay encoded.
    assert_match(%r{\A/api/v1/films/\.\.%2Fsaved%3Fx(=|%3D)1\z}, @requests.first.uri.path)
    assert_raises(ArgumentError) { client.film("..") }
    assert_raises(ArgumentError) { client.frame("") }
  end

  {
    [400, "bad_cursor"] => Filmstills::InvalidRequestError,
    [401, "unauthenticated"] => Filmstills::AuthenticationError,
    [403, "account_blocked"] => Filmstills::PermissionDeniedError,
    [404, "film_not_found"] => Filmstills::NotFoundError,
    [409, "folder_exists"] => Filmstills::InvalidRequestError,
    [410, "frame_removed"] => Filmstills::NotFoundError,
    [422, "validation_failed"] => Filmstills::InvalidRequestError,
    [429, "account_paused"] => Filmstills::RateLimitError,
    [429, "quota_exceeded"] => Filmstills::QuotaExceededError,
    [500, "server_error"] => Filmstills::ServerError
  }.each do |(status, code), expected|
    define_method(:"test_error_#{status}_#{code}") do
      api(error(status, code, 5, field: "q"))
      caught = assert_raises(expected) { client.search("neon") }
      assert_equal expected, caught.class
      assert_equal [status, code, {field: "q"}, "Sorry."], [caught.status, caught.code, caught.details, caught.message]
      assert_equal 5.0, caught.retry_after
      assert_equal 1, @requests.size, "an error that will not go away must not be repeated"
    end
  end

  def test_an_answer_that_is_not_json
    api({status: 403, body: "<html>"})
    caught = assert_raises(Filmstills::PermissionDeniedError) { client.folders }
    assert_equal "unexpected_response", caught.code
  end

  def test_busy_is_repeated_after_the_wait_the_api_asks_for
    api(error(429, "too_many_at_once", 3), error(503, "busy", 30), json({data: []}))
    assert_equal({data: []}, client.search("neon"))
    assert_equal [3.0, 30.0], @waits
  end

  def test_gives_up
    api(error(503, "busy", 1))
    assert_raises(Filmstills::ServerError) { client.search("neon") }
    assert_equal 3, @requests.size

    @requests.clear
    api(error(429, "rate_limited", 3600))
    assert_raises(Filmstills::RateLimitError) { client.search("neon") }
    assert_equal 1, @requests.size, "a wait longer than max_retry_wait is left to the caller"

    @requests.clear
    api(error(503, "busy", 1))
    assert_raises(Filmstills::ServerError) { client(max_retries: 0).search("neon") }
    assert_equal 1, @requests.size
  end

  def test_broken_connection
    api(Errno::ECONNREFUSED, json({data: []}))
    assert_equal [], client.folders
    assert_equal 1, @waits.size

    @requests.clear
    api(Net::ReadTimeout)
    caught = assert_raises(Filmstills::APIConnectionError) { client.order_clip(SHOT) }
    assert_match(/Could not reach/, caught.message)
    assert_equal 1, @requests.size, "an order may have gone through: it must not be sent twice"
  end

  def test_wait_for_clip
    clip = ->(status, **more) { json({clip: {id: "clp_1", status: status, error: nil, **more}}) }
    api(clip.call("queued"), clip.call("running"), clip.call("done", url: "https://filmstills.io/c/1.mp4"))
    assert_equal "https://filmstills.io/c/1.mp4", client.wait_for_clip("clp_1")[:url]
    assert_equal [2, 2], @waits

    api(clip.call("failed", error: "No video"))
    caught = assert_raises(Filmstills::ClipError) { client.wait_for_clip("clp_1") }
    assert_equal "No video", caught.message
    api(clip.call("running"))
    caught = assert_raises(Filmstills::ClipError) { client.wait_for_clip("clp_1", timeout: 1) }
    assert_match(/not ready/, caught.message)
  end

  def pages
    api(json({data: [1, 2], next_cursor: "two"}), json({data: [3], next_cursor: nil}))
  end

  def test_paginate
    pages
    assert_equal [1, 2, 3], client.paginate(:search, "neon", limit: 2).to_a
    assert_equal [nil, "two"], @requests.map { |request| query(request)["cursor"] }
    assert_equal ["2", "2"], @requests.map { |request| query(request)["limit"] }

    @requests.clear
    pages
    items = []
    client.paginate(:search, "neon", max_items: 2) { |item| items << item }
    assert_equal [1, 2], items
    assert_equal 1, @requests.size, "a page nobody needs must not be spent"

    assert_raises(ArgumentError) { client.paginate(:frame, SHOT).to_a }
  end

  def test_download
    Dir.mktmpdir do |dir|
      target = File.join(dir, "shot.webp")
      api({status: 200, body: "WEBP"})
      assert_equal target, client.download("https://filmstills.io/d/1.webp?signature=x", target)
      assert_equal "WEBP", File.binread(target)
      assert_nil @requests.first.headers["Authorization"]
      assert_equal "filmstills-ruby/#{Filmstills::VERSION}", @requests.first.headers["User-Agent"]
      assert_equal "WEBP", client.download("https://filmstills.io/d/1.webp")

      api({status: 403, body: "expired"})
      assert_raises(Filmstills::PermissionDeniedError) { client.download("https://filmstills.io/d/1.webp", target) }
      api(Errno::ECONNREFUSED)
      assert_raises(Filmstills::APIConnectionError) { client.download("https://filmstills.io/d/1.webp", target) }
      assert_equal ["shot.webp"], Dir.children(dir)
      assert_equal "WEBP", File.binread(target)
    end
  end

  def test_a_refused_or_broken_download_is_repeated
    link = "https://filmstills.io/d/1.webp?signature=x"
    Dir.mktmpdir do |dir|
      target = File.join(dir, "shot.webp")
      api(error(429, "too_many_at_once", 5), Errno::ECONNRESET, {status: 200, body: "WEBP"})
      assert_equal target, client.download(link, target)
      assert_equal "WEBP", File.binread(target)
      assert_equal 3, @requests.size
      assert_equal 5, @waits.first

      @requests.clear
      api(error(429, "too_many_at_once", 5))
      caught = assert_raises(Filmstills::RateLimitError) { client.download(link) }
      assert_equal "too_many_at_once", caught.code
      assert_equal 3, @requests.size

      @requests.clear
      api({status: 403, body: "expired"})
      assert_raises(Filmstills::PermissionDeniedError) { client.download(link) }
      assert_equal 1, @requests.size, "an expired link will not get better"
      assert_equal ["shot.webp"], Dir.children(dir)
    end
  end

  def test_download_follows_redirects
    stub_request(:get, "https://filmstills.io/d/1.webp").to_return(status: 302, headers: {"Location" => "/s/1.webp"})
    stub_request(:get, "https://filmstills.io/s/1.webp").to_return(status: 200, body: "WEBP")
    assert_equal "WEBP", client.download("https://filmstills.io/d/1.webp")
  end

  def test_api_key
    caught = assert_raises(Filmstills::Error) { Filmstills::Client.new }
    assert_match(/FILMSTILLS_API_KEY/, caught.message)
    ENV["FILMSTILLS_API_KEY"] = "fs_env"
    api
    Filmstills.new.folders
    assert_equal "Bearer fs_env", @requests.first.headers["Authorization"]
  end

  def first_request(api_key = nil, **options)
    api
    @requests.clear
    Filmstills::Client.new(api_key: api_key, **options).folders
    @requests.first
  end

  def test_space_around_the_key_is_removed
    ["fs_secret\n", "fs_secret\r\n", " \tfs_secret "].each do |key|
      assert_equal "Bearer fs_secret", first_request(key).headers["Authorization"]
      ENV["FILMSTILLS_API_KEY"] = key
      assert_equal "Bearer fs_secret", first_request.headers["Authorization"]
    end
  end

  def test_a_key_that_cannot_be_sent_is_not_shown
    ["fs_se\ncret", "fs_se\ecret", "fs_se\x7Fcret", "fs_se\u0441ret", "fs_se\u200Bcret"].each do |key|
      [-> { first_request(key) }, -> { ENV["FILMSTILLS_API_KEY"] = key and first_request }].each do |make|
        caught = assert_raises(Filmstills::Error) { make.call }
        assert_match(/characters/, caught.message)
        refute_includes caught.message + caught.inspect, "fs_"
        assert_nil caught.cause
      end
    end
  end

  def test_a_key_of_spaces_is_no_key
    caught = assert_raises(Filmstills::Error) { first_request(" \n") }
    assert_match(/No API key/, caught.message)
  end

  def test_the_key_is_not_in_inspect
    refute_includes client("fs_secret").inspect, "fs_secret"
  end

  def test_user_agent
    agent = "filmstills-ruby/#{Filmstills::VERSION}"
    [[nil, agent], ["", agent], ["my-gem/1.0", "my-gem/1.0 #{agent}"]].each do |name, expected|
      assert_equal expected, first_request("fs_test", user_agent: name).headers["User-Agent"]
    end
    ["my\ngem", "гем/1.0"].each do |name|
      assert_raises(ArgumentError) { first_request("fs_test", user_agent: name) }
    end
  end
end
