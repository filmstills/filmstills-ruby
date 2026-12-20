# Releasing

A release is needed when the API changes (`openapi.json`) or the client itself does, not with every release of the site.

1. `ruby scripts/generate.rb --fetch` takes the live API description and rewrites `sig/filmstills/types.rbs` and `lib/filmstills/api_version.rb`. Tests fail until new methods and parameters are added to `lib/filmstills/client.rb` and `sig/filmstills.rbs`.
2. Raise the version in `lib/filmstills/version.rb` and describe the change in `CHANGELOG.md`.
3. Merge to `main`, then push the tag: `git tag v0.1.0 && git push origin v0.1.0`.

GitHub Actions runs the tests and publishes to RubyGems. There is no token: RubyGems trusts the workflow `publish.yml` with the environment `rubygems` ([trusted publishing](https://guides.rubygems.org/trusted-publishing/)).

## Without Ruby on the machine

`scripts/docker.sh` runs a command in the Ruby image: `scripts/docker.sh bundle install`, then `scripts/docker.sh bundle exec rake` (tests, Standard, RBS). `RUBY_VERSION=3.1 scripts/docker.sh …` picks another Ruby.

## Checking against the live API

`examples/every_method.rb` calls every method with a real key, checks each answer against the RBS types and cleans up after itself; the command is at the top of the file. It spends a few searches, downloads and one clip of the plan.
