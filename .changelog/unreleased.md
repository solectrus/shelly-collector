<!--
Release notes for the next release. Add a line in the SAME commit that makes the
change. The release skill takes this file and empties it again.

What goes in: a change an operator can see or feel, in the data, the log or the
configuration. Not dependency bumps, refactorings, tests, CI, lint fixes. Not
the temperature (`temp`) either, because SOLECTRUS does not use it. A bug that
arose after the last release gets no line, because no operator has seen it.
If the change is reverted before the release, delete the line.

How to write it: one line, English, the words of the README. Name what changed
for the reader, not how it was built. Add "(#358)" when an issue or a discussion
drove the change, and the full name for another repository, as in
"(solectrus/solectrus#6308)". Under "Fixes", write what works now, and name in a
few words what went wrong before.

"Before the update" holds what a running installation has to act on. It stays
empty otherwise.

Keep every section, an empty one included.
-->

## Before the update

- If `SHELLY_INVERT_POWER` is active, it now also changes the sign of `power_a`, `power_b`, `power_c` and `power_d`. Before, it changed only `power`. If these fields are in use, make sure that their sign is correct after the update. Values that are already in InfluxDB stay the same.
- If no Shelly device is reachable for 10 minutes, the collector now saves its queue and stops, so that Docker can start it again. This repairs errors that a retry cannot, for example a host name that the container no longer resolves. Make sure that the container has a restart policy, for example `restart: unless-stopped` as in `compose.yml` (solectrus/solectrus#6308)

## New features

## Improvements

- With several local devices, a device that is switched off delays the other devices by 3 seconds at most. Before, it was up to 10 seconds in each interval.
- If the Shelly Cloud does not answer, the collector tries again after 10 seconds. Before, it waited up to 60 seconds.

## Fixes

- A Shelly EM, Shelly 3EM or Shelly PM Mini now reports its power through the Shelly Cloud when it is the only device. Before, the collector wrote 0 W. This was not tested with real devices, so feedback is welcome.
- The total power of a Shelly Pro 3EM or Shelly 3EM Gen3 with the profile `monophase` now includes all three channels. Before, the third channel was missing.
- The fourth channel of Gen1 devices is now included in the total power and written as `power_d`.
- For a device without a power value, the collector no longer writes 0 W. If it cannot use the data of a device at all, it writes a message to the log.
- The collector no longer skips current values of Gen1 devices from the Shelly Cloud as old data.

## Maintenance

- Updated to Ruby 4.1.0
- Updated dependencies
