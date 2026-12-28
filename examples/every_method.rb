# frozen_string_literal: true

# Calls every method of the client against the live API, cleaning up after itself.
# It spends about 30 calls, 4 searches, 2 downloads and 1 clip of your plan.
#
#   FILMSTILLS_API_KEY=fs_... ruby -Ilib examples/every_method.rb
#
# With the types checked against the answers (rbs from the Gemfile):
#
#   RBS_TEST_TARGET='Filmstills::*' RBS_TEST_RAISE=true \
#   RBS_TEST_OPT='-r uri -r net-http -r openssl -r json -r stringio -I sig' \
#   bundle exec ruby -Ilib -rrbs/test/setup examples/every_method.rb

require "filmstills"
require "tmpdir"

client = Filmstills::Client.new
step = ->(name, detail) { puts format("%-18s %s", name, detail) }

results = client.search("neon rain at night", shot: "wide", color: %w[teal orange], limit: 3)
shot = results[:data].first
step.call("search", "#{results[:data].size} shots, first #{shot[:id]} from #{shot.dig(:film, :title)}")

found = client.search_by_image(url: shot[:thumbnail_url], limit: 3)
step.call("search_by_image", "url: #{found[:data].size} shots")

Dir.mktmpdir do |dir|
  path = File.join(dir, "shot.webp")
  client.download(client.image(shot[:id], width: 1280)[:url], path)
  step.call("image + download", "#{File.size(path)} bytes, 1280 px")
  found = client.search_by_image(path, limit: 3)
  step.call("search_by_image", "file: first #{found[:data].first[:id]}")
end

line = client.lines("you're gonna need a bigger boat", limit: 3)[:data].find { |item| !item[:frame][:placeholder] }
step.call("lines", "#{line[:text]} at #{line[:timecode]}")

step.call("similar", "#{client.similar(shot[:id], limit: 3)[:data].size} shots")
step.call("frame", "#{client.frame(shot[:id])[:neighbors].size} neighbours")

order = client.order_clip(line[:frame][:id], time: line[:time], end: line[:end])
clip = client.wait_for_clip(order[:id], timeout: 180)
step.call("order_clip + wait", "#{clip[:id]} #{clip[:status]}, #{clip[:duration]} s")
step.call("clip", client.clip(clip[:id])[:status])
step.call("download clip", "#{client.download(clip[:url]).bytesize} bytes")

films = client.films(sort: "year", limit: 3)
step.call("films", "#{films[:total]} films, newest #{films[:data].first[:title]}")
slug = shot.dig(:film, :slug)
step.call("film", "#{client.film(slug)[:title]}, palette #{client.film(slug)[:palette]&.first(3)}")
step.call("film_frames", "#{client.film_frames(slug, limit: 3)[:data].size} shots")
step.call("paginate", "#{client.paginate(:film_frames, slug, limit: 2, max_items: 5).count} shots over pages")

folder = client.create_folder("ruby sdk check")
step.call("create_folder", "#{folder[:id]} #{folder[:name]}")
step.call("rename_folder", client.rename_folder(folder[:id], "ruby sdk check 2")[:name])
step.call("save", client.save(shot[:id])[:id])
step.call("add_to_folder", client.add_to_folder(folder[:id], shot[:id])[:folders].inspect)
step.call("saved", "#{client.saved(folder: folder[:id])[:total]} in the folder")
step.call("folders", "#{client.folders.size} folders")
step.call("remove_from_folder", client.remove_from_folder(folder[:id], shot[:id])[:folders].inspect)
step.call("save to folders", client.save(shot[:id], folders: [folder[:id]])[:folders].inspect)
step.call("unsave", client.unsave(shot[:id]).inspect)
step.call("delete_folder", client.delete_folder(folder[:id]).inspect)

account = client.limits
step.call("limits", "plan #{account[:plan]}, calls left #{account[:limits][:calls][:remaining].inspect}")

begin
  client.frame("00000000000000000000000000")
rescue Filmstills::NotFoundError => e
  step.call("errors", "#{e.class}: #{e.status} #{e.code}")
end
