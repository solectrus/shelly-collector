[![Continuous integration](https://github.com/solectrus/shelly-collector/actions/workflows/push.yml/badge.svg)](https://github.com/solectrus/shelly-collector/actions/workflows/push.yml)
[![Maintainability](https://qlty.sh/gh/solectrus/projects/shelly-collector/maintainability.svg)](https://qlty.sh/gh/solectrus/projects/shelly-collector)
[![wakatime](https://wakatime.com/badge/user/697af4f5-617a-446d-ba58-407e7f3e0243/project/018dc198-44e2-4b00-bb01-a7b07d445b01.svg)](https://wakatime.com/badge/user/697af4f5-617a-446d-ba58-407e7f3e0243/project/018dc198-44e2-4b00-bb01-a7b07d445b01)
[![Code Coverage](https://qlty.sh/gh/solectrus/projects/shelly-collector/coverage.svg)](https://qlty.sh/gh/solectrus/projects/shelly-collector)

# Shelly Collector

Collects electricity consumption data from Shelly energy meters and transfers it to InfluxDB 2

## Supported devices

The collector supports Shelly devices of all generations that measure power. It was tested with these devices:

| Generation | Devices |
| --- | --- |
| Gen1 | Shelly EM, Shelly 3EM, Shelly Plug S, Shelly Plug E |
| Gen2 | Shelly Plus Plug S, Shelly Pro 1PM, Shelly Pro 4PM, Shelly Pro EM-50, Shelly Pro 3EM, Shelly Pro 3EM 3CT63 |
| Gen3 | Shelly Plug S Gen3, Shelly PM Mini Gen3, Shelly 1PM Mini Gen3 |

Gen4 devices use the same interface as Gen2 and Gen3, so they will probably work, but they were not tested.

The Shelly Pro 3EM can measure three phases together (profile `triphase`) or three separate channels (profile `monophase`). The collector supports both profiles.

The collector also reads the temperature of sensors such as the Shelly H&T Gen3 and the Shelly BLU H&T. Use the Shelly Cloud for these sensors, because local access is usually not possible.

The collector does not read the power of these devices:

- Devices that control a roller shutter, for example a Shelly Plus 2PM with the profile `cover`
- Dimmers and LED controllers of Gen2 and later
- Devices without a power meter, for example the Shelly Plus 1

If a device sends neither power nor temperature, the collector writes the message `No power or temperature found` to the log.

## Data sources

There are two ways to get the data from the Shelly devices: Via local access (HTTP) or via the Shelly Cloud API.

## Requirements

Linux machine with Docker installed, InfluxDB 2 database

## Getting started

1. Prepare a Linux box (Raspberry Pi, Synology NAS, ...) with Docker installed

2. Make sure your InfluxDB2 database is ready (not subject of this README)

3. Prepare an `.env` file (see `.env.example`)

4. Run the Docker container on your Linux box:

   ```bash
   docker compose up
   ```

The Docker image support multiple platforms: `linux/amd64`, `linux/arm64`, `linux/arm/v7`

## Output

The Shelly Collector sends the following data to InfluxDB (stored as fields in the given measurement):

- `power_a` (in W, if available)
- `power_b` (in W, if available)
- `power_c` (in W, if available)
- `power_d` (in W, if available)
- `power` (in W, stores `power_a + power_b + power_c + power_d` if not available)
- `response_duration` (in milliseconds)
- `temp` (in °C, if available)

For a device that measures only the temperature, for example a Shelly H&T, the collector sends `temp` and `response_duration` but no power fields.

By default, all numeric values are stored as floating-point numbers in InfluxDB. If you need integer values for power measurements instead (e.g., when migrating from Home Assistant), you can set the power data type to integer using the `INFLUX_POWER_DATA_TYPE` environment variable:

```bash
INFLUX_POWER_DATA_TYPE=Integer
```

This will affect all power-related fields (`power`, `power_a`, `power_b`, `power_c`, `power_d`) while keeping other fields like `temp` and `response_duration` as floats. This is useful when you previously stored power values as integers and want to avoid InfluxDB type conflicts.

## Multiple devices

A single collector instance can handle multiple Shelly devices. Use comma-separated values for `SHELLY_HOST` (local) or `SHELLY_DEVICE_ID` (cloud) together with a matching list of `INFLUX_MEASUREMENT` names. Each device writes to its own measurement in InfluxDB.

- Local devices are queried in parallel (one HTTP request per device).
- Cloud devices are fetched in a single batch request (v2 API, automatically split into chunks of 10).

Per-device options can be set either as a single value (applied to all devices) or as a comma-separated list matching the number of devices: `SHELLY_PASSWORD` (local only), `SHELLY_INVERT_POWER`, `INFLUX_MODE`, `INFLUX_POWER_DATA_TYPE`.

The following settings always apply to all devices and cannot be set per device: `SHELLY_INTERVAL`, `SHELLY_CLOUD_SERVER`, `SHELLY_AUTH_KEY`, and all InfluxDB connection settings (`INFLUX_HOST`, `INFLUX_PORT`, `INFLUX_SCHEMA`, `INFLUX_TOKEN`, `INFLUX_ORG`, `INFLUX_BUCKET`). Mixing local and cloud devices in one instance is not supported — use separate containers for that.

Example (local, two devices):

```bash
SHELLY_HOST=192.168.1.10,192.168.1.20
SHELLY_PASSWORD=pass1,
INFLUX_MEASUREMENT=meter1,meter2
```

Example (cloud, two devices):

```bash
SHELLY_DEVICE_ID=id1,id2
INFLUX_MEASUREMENT=meter1,meter2
```

## Restart after a lost connection

If no Shelly device is reachable for 10 minutes, the collector stops with exit code 1. A restart of the container can repair errors that a retry cannot, for example a host name that the container no longer resolves. Before it stops, the collector writes the last error to the log and saves its queue for the next start.

Only failed requests count. If at least one device responds, the collector continues. The following errors do not stop the collector, because a restart cannot repair them:

- A device or the Shelly Cloud refuses the password or the auth key.
- With the Shelly Cloud, a device is offline or sends old data.
- A device responds without a power value and without a temperature, for example because the collector does not support it. The collector then writes a message to the log and sends no data for this device to InfluxDB.

The collector does not start again by itself. Run the container with a restart policy, for example `restart: unless-stopped` as in `compose.yml`. If the devices are still unreachable after the restart, the collector stops again after 10 minutes.

## License

Copyright (c) 2024-2026 Georg Ledermann, released under the MIT License
