# frozen_string_literal: true

require "json"
require "net/http"
require "openssl"
require "stringio"
require "uri"

module Filmstills
  # Client of the filmstills API. Answers are hashes with symbol keys and the fields of the API reference
  # (https://filmstills.io/docs/api); their types are in sig/filmstills/types.rbs.
  #
  #   client = Filmstills::Client.new # reads FILMSTILLS_API_KEY
  #   client.search("neon rain at night", shot: "wide")[:data]
  #
  # When the API is busy or the connection breaks, a request is repeated max_retries times, waiting at most
  # max_retry_wait seconds. A gem built on this client names itself in user_agent, such as "my-gem/1.0": it goes
  # before the name of the client in the User-Agent header.
  class Client
    BASE_URL = "https://filmstills.io/api/v1"
    USER_AGENT = "filmstills-ruby/#{VERSION}"

    # Worth another try: the request was refused before any work was done.
    RETRY_CODES = %w[rate_limited too_many_at_once busy].freeze
    # Methods whose answers have pages.
    PAGES = %i[search lines films film_frames saved].freeze
    # Errors of a connection that broke or did not answer.
    CONNECTION_ERRORS = [
      IOError, SystemCallError, SocketError, Timeout::Error, OpenSSL::SSL::SSLError, Net::HTTPBadResponse,
      Net::ProtocolError
    ].freeze

    def initialize(api_key: nil, base_url: BASE_URL, timeout: 30, max_retries: 2, max_retry_wait: 60, user_agent: nil)
      @api_key = check_key(api_key || ENV.fetch("FILMSTILLS_API_KEY", nil))
      @base_url = base_url.to_s.sub(%r{/+\z}, "")
      @timeout = timeout
      @max_retries = max_retries
      @max_retry_wait = max_retry_wait
      @user_agent = product(user_agent)
    end

    # The key stays out of #inspect, and so out of logs and error pages.
    def inspect = "#<#{self.class.name} base_url=#{@base_url.inspect}>"

    # Search

    # Finds shots by a description in English of what one frame shows. color is one color or two ("teal,orange" or
    # ["teal", "orange"]), film is a film slug, limit is 1-60.
    # actor is a name or a slug: only shots with this actor (Pro x10 only).
    def search(q, shot: nil, light: nil, color: nil, faces: nil, aspect: nil, kind: nil, decade: nil, film: nil,
      actor: nil, limit: nil, cursor: nil)
      query = {q: q, shot: shot, light: light, color: join(color), faces: faces, aspect: aspect, kind: kind,
               decade: decade, film: film, actor: actor, limit: limit, cursor: cursor}
      call(:get, "/search", query: query)
    end

    # Finds shots that look like an image: a file (its path or an open IO; bytes in a StringIO) or a public link in
    # url. JPEG, PNG or WebP up to 5 MB; limit is 1-120.
    def search_by_image(image = nil, url: nil, shot: nil, light: nil, color: nil, faces: nil, aspect: nil, kind: nil,
      decade: nil, film: nil, limit: nil)
      raise ArgumentError, "pass either image or url" if image.nil? == url.nil?

      fields = {url: url, shot: shot, light: light, color: join(color), faces: faces, aspect: aspect, kind: kind,
                decade: decade, film: film, limit: limit}
      return call(:post, "/search/image", json: fields) if image.nil?

      call(:post, "/search/image", form: fields, image: read_image(image))
    end

    # Finds where a line of dialogue is spoken, in English, and the shot on screen. limit is 1-50.
    # No clean shot at that line: its frame has placeholder: true, and the id of that frame opens nothing.
    def lines(q, film: nil, limit: nil, cursor: nil)
      call(:get, "/lines", query: {q: q, film: film, limit: limit, cursor: cursor})
    end

    # Shots that look like this one, from any film. limit is 1-60.
    def similar(frame_id, shot: nil, light: nil, color: nil, faces: nil, aspect: nil, kind: nil, decade: nil,
      film: nil, limit: nil)
      query = {shot: shot, light: light, color: join(color), faces: faces, aspect: aspect, kind: kind,
               decade: decade, film: film, limit: limit}
      call(:get, "/frames/#{segment(frame_id)}/similar", query: query)
    end

    # Shots and clips

    # One shot with its film and its neighbours. Lists already carry each shot: do not fetch them one by one.
    # faces: true adds people: where each face is. names: true also adds the actor and the character of each face; names
    # have a daily limit, and people_note says when it is used up.
    def frame(frame_id, faces: nil, names: nil)
      call(:get, "/frames/#{segment(frame_id)}", query: {faces: faces, names: names})
    end

    # A link to the image: 480, 960 (default), 1280 or 1920 px wide. Above 480 px it counts as a download.
    def image(frame_id, width: nil)
      call(:get, "/frames/#{segment(frame_id)}/image", query: {w: width})
    end

    # Orders a clip of the shot; for a line of dialogue pass its time and end. It may not be ready yet.
    def order_clip(frame_id, format: nil, time: nil, end: nil)
      finish = binding.local_variable_get(:end)
      call(:post, "/frames/#{segment(frame_id)}/clips", json: {format: format, time: time, end: finish})[:clip]
    end

    # The state of an ordered clip. Asking about a clip that is not ready is free.
    def clip(clip_id)
      call(:get, "/clips/#{segment(clip_id)}")[:clip]
    end

    # Waits until the clip is ready and returns it with its url. Raises ClipError if it failed or took too long.
    def wait_for_clip(clip_id, timeout: 120, interval: 2)
      deadline = now + timeout
      loop do
        clip = clip(clip_id)
        return clip if clip[:status] == "done"
        raise ClipError, clip[:error] || "The clip could not be made." if clip[:status] == "failed"
        if now + interval > deadline
          raise ClipError, "Clip #{clip_id} is not ready after #{timeout} s; ask again later with clip."
        end

        sleep(interval)
      end
    end

    # The file behind a link from image, 960 px or wider, or from a clip: saved to path, which is returned, or
    # returned as a binary String without a path. The API key is not sent. Thumbnails and previews are for showing
    # to people: the site may refuse them to programs. A download that was refused because too many run at once, or
    # broke off, is repeated like any other request.
    def download(url, path = nil)
      return retrying { fetch_file(URI(url)) { |response| response.read_body } } if path.nil?

      part = "#{path}.part"
      begin
        retrying do
          File.open(part, "wb") do |file|
            fetch_file(URI(url)) { |response| response.read_body { |chunk| file.write(chunk) } }
          end
        end
        File.rename(part, path)
      ensure
        File.delete(part) if File.exist?(part)
      end
      path
    end

    # Films

    # The catalog. letter is A-Z or # for digits and other; limit is 1-100.
    def films(letter: nil, decade: nil, kind: nil, sort: nil, limit: nil, cursor: nil)
      call(:get, "/films", query: {letter: letter, decade: decade, kind: kind, sort: sort, limit: limit, cursor: cursor})
    end

    # A film and its numbers: shot length, aspect ratio, palette and more.
    def film(slug)
      call(:get, "/films/#{segment(slug)}")
    end

    # The best shots of a film. limit is 1-100. actor is a name or a slug: all shots of this actor in the film, in story
    # order (Pro x10 only).
    def film_frames(slug, actor: nil, limit: nil, cursor: nil)
      call(:get, "/films/#{segment(slug)}/frames", query: {actor: actor, limit: limit, cursor: cursor})
    end

    # Saved shots and folders

    # Your saved shots, newest first; with folder, only the shots of that folder. limit is 1-100.
    def saved(folder: nil, limit: nil, cursor: nil)
      call(:get, "/saved", query: {folder: folder, limit: limit, cursor: cursor})
    end

    # Saves a shot. With folders, puts it in exactly these folders; without, its folders stay as they are.
    def save(frame_id, folders: nil)
      call(:put, "/saved/#{segment(frame_id)}", json: {folders: folders})
    end

    # Takes a shot out of your saved shots and every folder.
    def unsave(frame_id)
      call(:delete, "/saved/#{segment(frame_id)}")
    end

    # Your folders.
    def folders
      call(:get, "/folders")[:data]
    end

    # Creates a folder, or returns the one you already have with this name.
    def create_folder(name)
      call(:post, "/folders", json: {name: name})
    end

    # Renames a folder.
    def rename_folder(folder_id, name)
      call(:patch, "/folders/#{segment(folder_id)}", json: {name: name})
    end

    # Deletes a folder; its shots stay saved.
    def delete_folder(folder_id)
      call(:delete, "/folders/#{segment(folder_id)}")
    end

    # Adds a shot to a folder, saving it if needed.
    def add_to_folder(folder_id, frame_id)
      call(:put, "/folders/#{segment(folder_id)}/frames/#{segment(frame_id)}")
    end

    # Takes a shot out of a folder; it stays saved.
    def remove_from_folder(folder_id, frame_id)
      call(:delete, "/folders/#{segment(folder_id)}/frames/#{segment(frame_id)}")
    end

    # Account

    # What your account has left: calls, searches, downloads and clips, and when each resets. Free, and works when the
    # quota is used up. In limit, nil means no limit and 0 means not in your plan.
    def limits
      call(:get, "/limits")
    end

    # Pages

    # Goes through the items of every page: paginate(:search, "neon rain", max_items: 200) { |shot| ... }.
    # Without a block, returns an Enumerator. Works with search, lines, films, film_frames and saved.
    # Each page is one call of your plan.
    def paginate(method, *args, max_items: nil, **params, &block)
      method = method.to_sym
      raise ArgumentError, "#{method} has no pages; use one of #{PAGES.join(", ")}" unless PAGES.include?(method)
      return enum_for(:paginate, method, *args, max_items: max_items, **params) unless block

      count = 0
      more = true
      while more && (max_items.nil? || count < max_items)
        page = public_send(method, *args, **params)
        page[:data].each do |item|
          break if max_items && count >= max_items

          yield item
          count += 1
        end
        params[:cursor] = page[:next_cursor]
        more = !params[:cursor].nil?
      end
      nil
    end

    private

    def call(method, path, query: nil, json: nil, form: nil, image: nil)
      uri = URI(@base_url + path)
      query = clean(query || {})
      uri.query = URI.encode_www_form(query) unless query.empty?
      attempt = 0
      loop do
        refusal = nil
        cause = nil
        begin
          response = request(uri, build(method, uri, json: json, form: form, image: image))
          body = parse(response.body)
          return body if response.is_a?(Net::HTTPSuccess) && !body.nil?

          refusal = APIError.from_response(response.code.to_i, body, retry_after(response))
        rescue *CONNECTION_ERRORS => e
          cause = e
        end
        delay = (attempt < @max_retries) ? retry_delay(refusal, method, attempt) : nil
        if delay.nil?
          raise refusal if refusal

          raise APIConnectionError, "Could not reach the filmstills API: #{cause.class}: #{cause.message}"
        end
        attempt += 1
        sleep(delay)
      end
    end

    def build(method, uri, json:, form:, image:)
      request = Net::HTTP.const_get(method.to_s.capitalize).new(uri.request_uri)
      request["Accept"] = "application/json"
      request["Authorization"] = "Bearer #{@api_key}"
      request["User-Agent"] = @user_agent
      if json
        request["Content-Type"] = "application/json"
        request.body = JSON.generate(clean(json))
      elsif image
        fields = clean(form || {}).map { |name, value| [name.to_s, value.to_s] }
        fields << ["image", StringIO.new(image), {filename: "image", content_type: "application/octet-stream"}]
        request.set_form(fields, "multipart/form-data")
      end
      request
    end

    def request(uri, request)
      Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: @timeout,
        read_timeout: @timeout, write_timeout: @timeout) do |http|
        http.request(request)
      end
    end

    # The file behind a link, following redirects; the block reads the body of the answer.
    def fetch_file(uri, redirects = 5, &block)
      Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: @timeout,
        read_timeout: @timeout) do |http|
        http.request(Net::HTTP::Get.new(uri.request_uri, "User-Agent" => @user_agent)) do |response|
          case response
          when Net::HTTPSuccess then return yield(response)
          when Net::HTTPRedirection
            raise APIConnectionError, "The download failed: too many redirects" if redirects.zero?

            return fetch_file(uri + response["Location"], redirects - 1, &block)
          else raise APIError.from_response(response.code.to_i, parse(response.body), retry_after(response))
          end
        end
      end
    rescue *CONNECTION_ERRORS => e
      raise APIConnectionError, "The download failed: #{e.class}: #{e.message}"
    end

    # Runs a download again when it is worth another try.
    def retrying
      attempt = 0
      begin
        yield
      rescue APIError, APIConnectionError => e
        refusal = e if e.is_a?(APIError)
        delay = (attempt < @max_retries) ? retry_delay(refusal, :get, attempt) : nil
        raise if delay.nil?

        attempt += 1
        sleep(delay)
        retry
      end
    end

    # Seconds to wait before another try, or nil when there should be none. No refusal: the connection broke.
    def retry_delay(refusal, method, attempt)
      safe = method != :post # a POST may have worked before the connection broke
      again = refusal ? RETRY_CODES.include?(refusal.code) || (safe && [502, 503, 504].include?(refusal.status)) : safe
      return nil unless again

      wait = refusal&.retry_after
      return (wait <= @max_retry_wait) ? wait : nil if wait

      [@max_retry_wait, 0.5 * 2**attempt * (1 + rand / 4)].min
    end

    def parse(text)
      JSON.parse(text.to_s, symbolize_names: true)
    rescue JSON::ParserError
      nil
    end

    def retry_after(response)
      Float(response["Retry-After"].to_s, exception: false)
    end

    def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    # Set values only. An empty list is a value: save(id, folders: []) takes a shot out of every folder.
    def clean(values) = values.compact

    def join(color) = color.is_a?(Array) ? color.join(",") : color

    def read_image(image)
      return image.read if image.respond_to?(:read)

      File.binread(image)
    end

    # One part of a path. Never lets an id reach another endpoint.
    def segment(value)
      text = value.to_s
      raise ArgumentError, "not a valid id: #{text.inspect}" if text.delete(".").empty?

      text.b.gsub(/[^A-Za-z0-9\-_~.]/) { |char| format("%%%02X", char.ord) }
    end

    # The key, fit for a header. It never goes into an error message.
    def check_key(value)
      key = value.to_s.strip
      if key.empty?
        raise Error, "No API key: pass api_key or set FILMSTILLS_API_KEY. Get a key at https://filmstills.io/account/api"
      end
      unless key.match?(/\A[\x20-\x7e]+\z/)
        raise Error, "The API key has characters that no key has, such as a line break inside it or a letter that " \
          "is not Latin. Check api_key or FILMSTILLS_API_KEY."
      end
      key
    end

    # The User-Agent: the name of the gem built on the client, if it gave one, then the client itself.
    def product(name)
      name = name.to_s.strip
      unless name.empty? || name.match?(/\A[\x20-\x7e]+\z/)
        raise ArgumentError, "user_agent must be plain ASCII text in one line, such as my-gem/1.0"
      end
      "#{name} #{USER_AGENT}".lstrip
    end
  end
end
