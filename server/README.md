# Rocketry API

Keeps a copy of upcoming launches from [Launch Library 2](https://ll.thespacedevs.com/docs/) and serves it to the app, so that phones don't use up its limit of 15 requests an hour.

One request downloads the last 7 days' launches and the next ones, up to 100, with their webcasts, timelines and photos. It runs every 10 minutes, or every 5 within an hour of a launch, and never more than 14 times an hour. A failed download is tried again after 2 minutes. Changes to a launch's time, status or webcast, and withdrawn launches, are recorded in the `changes` table for the notifications to come.

| Endpoint | Answer |
| --- | --- |
| `GET /v1/launches` | Launches in Launch Library's format, soonest first, with only the fields the app reads |
| `GET /v1/launches/{id}` | One launch, with its photo, timeline and webcasts |
| `GET /health` | 200 if a download worked in the last hour, otherwise 503 |

When the last good download is over 2 hours old, the launch endpoints answer 503, and the app should ask Launch Library itself.

## Settings

| Variable | Default | |
| --- | --- | --- |
| `ROCKETRY_ADDR` | `:8080` | Address to listen on |
| `ROCKETRY_DB` | `rocketry.db` | SQLite file |
| `LL2_URL` | `https://ll.thespacedevs.com/2.3.0` | Use `https://lldev.thespacedevs.com/2.3.0` in development: it has no limit, but old data |
| `LL2_TOKEN` | none | Launch Library key, for a higher limit |

## Development

```sh
go test ./...
LL2_URL=https://lldev.thespacedevs.com/2.3.0 go run .
```

## Deployment

It runs as a systemd service in a Debian 13 container. Build it, copy it into the container along with the files in `deploy/`, and run `install.sh` there. The same steps update it.

```sh
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -o deploy/rocketry-api .
```

Settings that are secret go in `/etc/rocketry-api.env` in the container.

The public address is `https://api.rocketry.app`. A Cloudflare Tunnel, run by the `cloudflared` service in the same container, connects it to port 8080, so no port is open on the router. Its settings are in `/etc/cloudflared/`. `cloudflared` doesn't update itself: run `apt-get update && apt-get upgrade` in the container now and then.
