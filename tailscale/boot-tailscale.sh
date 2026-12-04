#!/usr/bin/env bash
set -euo pipefail

# The logged-in file needs its own StateDirectory because this unit drops CAP_DAC_OVERRIDE
# and /var/lib/tailscale is 0700 to tailscaled's DynamicUser.
logged_in_file=$STATE_DIRECTORY/logged-in
if [ ! -f "$logged_in_file" ]; then
    # The auth key passes through a file (private /tmp) so it stays out of argv.
    auth_key_file=$(mktemp)
    /opt/scripts/fetch-parameter.sh tailscale-auth-key > "$auth_key_file"

    tailscale up --auth-key="file:$auth_key_file" --hostname=bootc-sealed-vm --advertise-tags=tag:vm \
        --accept-dns=false --accept-routes=false --ssh=false
    rm "$auth_key_file"
    touch "$logged_in_file"
fi

# tailscale serve exits unless the node is running or starting, which it is once it holds its IPs.
until tailscale ip -4 >/dev/null 2>&1; do sleep 1; done

# Serve configuration persists in tailscaled state, so every boot resets it to match this file.
# PostgreSQL and Stalwart end each connection's TLS under the tailnet CA (see boot-configuration.sh).
tailscale serve reset
tailscale serve --bg --tcp 5432 tcp://127.0.0.1:5432
# Stalwart's loopback listeners require a PROXY header, which names the client's tailnet address
# (see plan.jq). 443 serves JMAP, CalDAV, CardDAV, and WebDAV.
tailscale serve --bg --tcp 443 --proxy-protocol 2 tcp://127.0.0.1:8443
tailscale serve --bg --tcp 993 --proxy-protocol 2 tcp://127.0.0.1:993
tailscale serve --bg --tcp 465 --proxy-protocol 2 tcp://127.0.0.1:465
# publish-tlsa.sh reads Stalwart's own certificate here for the DANE TLSA record, because many
# networks block outbound port 25.
tailscale serve --bg --tcp 25 --proxy-protocol 2 tcp://127.0.0.1:25
