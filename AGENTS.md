# Shelly Collector

Plain Ruby service (no Rails). It reads power and temperature from Shelly
devices, by local access or through the Shelly Cloud, and writes them to
InfluxDB.

## Changelog

If an operator can see or feel a change, add a line to
`.changelog/unreleased.md` in the same commit. The file carries the rules for
the wording. The release skill turns it into the GitHub release notes and
empties it.

## Mandatory linting

After a change to Ruby code, run `bundle exec rubocop` and fix what it reports
(`-A` auto-corrects, review the result).

## Testing

`bundle exec rspec [path]`. CI requires a line coverage of 100%.
