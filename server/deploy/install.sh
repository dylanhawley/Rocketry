#!/bin/sh
# Installs or updates the service. Run as root inside the container, with the built
# rocketry-api and rocketry-api.service next to this script.
set -eu
cd "$(dirname "$0")"

id rocketry >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin rocketry
install -m 0755 rocketry-api /usr/local/bin/rocketry-api.new
mv /usr/local/bin/rocketry-api.new /usr/local/bin/rocketry-api
install -m 0644 rocketry-api.service /etc/systemd/system/rocketry-api.service
systemctl daemon-reload
systemctl enable rocketry-api
systemctl restart rocketry-api
systemctl --no-pager --lines=0 status rocketry-api
