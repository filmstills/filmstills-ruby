# filmstills for Ruby

Official client for the [filmstills](https://filmstills.io/?utm_source=rubygems) API: search reference shots from real films by description, by image or by a line of dialogue, and get stills and short clips.

```bash
gem install filmstills
```

Ruby 3.1 or newer; no dependencies, RBS types included. Create an API key at [filmstills.io/account/api](https://filmstills.io/account/api?utm_source=rubygems); the free plan includes the API.

## Quick start

```ruby
require "filmstills"

client = Filmstills::Client.new # reads FILMSTILLS_API_KEY, or pass api_key: "fs_…"

results = client.search("neon rain at night", shot: "wide", light: "low_key", limit: 10)
results[:data].each do |shot|
  puts [shot.dig(:film, :title), shot[:timecode], shot[:url]].join(" ")
end

# Save the first one, 1280 px wide
link = client.image(results[:data].first[:id], width: 1280)
client.download(link[:url], "shot.webp")
```

Describe in English what one frame shows: people, objects, place, light, framing.

## More

```ruby
# By image: a file (a path or an open IO) or a public link
client.search_by_image("reference.jpg", limit: 20)
client.search_by_image(url: "https://example.com/reference.jpg")

# By a line of dialogue, with a clip of the whole line
line = client.lines("you're gonna need a bigger boat")[:data].first
if line[:frame][:placeholder] # no clean shot at that line: nothing to download or cut
  puts "No shot at #{line[:timecode]}"
else
  clip = client.order_clip(line[:frame][:id], time: line[:time], end: line[:end])
  clip = client.wait_for_clip(clip[:id])
  client.download(clip[:url], "line.mp4")
end

# More like this shot
client.similar("1RNJ47E65GH2BH8VGS9ZM5H3BV")

# Films
client.film("blade-runner-2049-2017")[:palette]
client.film_frames("blade-runner-2049-2017")

# Who is in the shot: a box for each face, the actor and the character
(client.frame("1RNJ47E65GH2BH8VGS9ZM5H3BV", names: true)[:people] || []).each do |face|
  puts [face.dig(:person, :name), face[:character], face[:box]].join(" ")
end

# Only shots with an actor (Pro ×10)
client.search("close-up, neon light", actor: "ryan-gosling")
client.film_frames("blade-runner-2049-2017", actor: "ryan-gosling")

# Every page, one by one (each page is one call of your plan)
client.paginate(:search, "empty diner", max_items: 100).each do |shot|
  puts shot[:url]
end

# Your saved shots
folder = client.create_folder("Neon nights")
client.save("1RNJ47E65GH2BH8VGS9ZM5H3BV", folders: [folder[:id]])
```

Answers are hashes with symbol keys and the fields of the [API reference](https://filmstills.io/docs/api?utm_source=rubygems). Their types are in [`sig/filmstills/types.rbs`](sig/filmstills/types.rbs), generated from the API description, for Steep and editors that read RBS.

`download(url)` without a path returns the file as a binary String.

## Errors

```ruby
begin
  client.search("neon rain at night")
rescue Filmstills::QuotaExceededError => e
  puts "Used up until #{e.details[:resets_at]}"
rescue Filmstills::APIError => e
  puts "#{e.status} #{e.code} #{e.message}"
end
```

| Error | When |
|---|---|
| `InvalidRequestError` | 400, 409, 422: something in the request is wrong |
| `AuthenticationError` | 401: no key, or a wrong one |
| `PermissionDeniedError` | 403 |
| `NotFoundError` | 404, 410: no such shot, film, clip or folder |
| `RateLimitError` | 429: too many requests |
| `QuotaExceededError` | 429: your plan is used up for now (a kind of `RateLimitError`) |
| `ServerError` | 5xx |
| `APIConnectionError` | no answer |
| `ClipError` | a clip failed or was not ready in time |

All of them are `Filmstills::Error`. When the API is busy or the connection breaks, the client tries again, twice by default: `Filmstills::Client.new(max_retries: 0)` turns this off.

## Building a gem on it

Name your gem in `user_agent`, so that its requests can be told apart:

```ruby
client = Filmstills::Client.new(user_agent: "my-gem/1.0") # User-Agent: my-gem/1.0 filmstills-ruby/…
```

## Limits

Calls, searches, downloads and clips count against [your plan](https://filmstills.io/pricing?utm_source=rubygems). The API takes up to 60 requests a minute, up to 3 searches at a time and up to 3 parallel downloads of images 960 px and wider.

What your account has left, and when it resets; asking is free and works when the quota is used up:

```ruby
left = client.limits[:limits][:downloads]
puts "#{left[:remaining]} of #{left[:limit]} until #{left[:resets_at]}" # nil in limit: no limit
```

## Other ways in

- [filmstills for JavaScript and TypeScript](https://github.com/filmstills/filmstills-js)
- [filmstills for Python](https://github.com/filmstills/filmstills-python)
- [filmstills for PHP](https://github.com/filmstills/filmstills-php)
- [MCP server](https://filmstills.io/api?utm_source=rubygems) for Claude, ChatGPT, Cursor and other assistants

## License

MIT, for this client. Film stills belong to their rights holders; see the [terms](https://filmstills.io/terms?utm_source=rubygems).
