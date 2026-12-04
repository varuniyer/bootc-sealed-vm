#!/usr/bin/env bash
set -euo pipefail

# The stalwart-check stage runs this with the Stalwart release the build verified. Stalwart drops a
# setting it does not know without an error, so the stage fails unless the server stores every value
# plan.jq sets, in a new store and in one that the previous image's Stalwart made.
mkdir -p /run/stalwart /var/lib/stalwart
cd /run/stalwart
openssl genpkey -quiet -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out dkim-key
openssl genpkey -quiet -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out web-push-key
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -noenc -keyout tailnet-key -out tailnet-certificate -subj /CN=check.example.org -addext subjectAltName=DNS:check.example.org -days 1 2>/dev/null
printf 'relay-password' > relay-password

# Renders the plan.jq at $1 without the ACME provider, because creating it registers an account with
# Let's Encrypt, and the domain then takes its certificates by hand.
render_plan() {
    jq -nc --arg domain example.org --arg mail_alias_domains example.net --arg acme_email postmaster@example.org --arg dkim_selector check --arg mail_user mailbox \
        --arg mail_password_hash '$2b$12$abcdefghijklmnopqrstuuJ4cFbVvWq0bZ0m3F3y1mDq0Jx6zv5XW' -f "$1" | \
        jq -c 'select(.object != "AcmeProvider") | if .object == "Domain" then .value.domain.certificateManagement = {"@type": "Manual"} else . end'
}
server_pid=
stop_server() { [ -z "$server_pid" ] || { kill "$server_pid"; wait "$server_pid" || true; server_pid=; }; }
trap stop_server EXIT
# Starts the server $1 in recovery mode, as stalwart-apply.sh does, and applies the rendered plan $3
# with the CLI $2.
apply_plan() {
    local admin_secret
    admin_secret=$(head -c 32 /dev/urandom | base64)
    STALWART_RECOVERY_MODE=1 STALWART_RECOVERY_MODE_PORT=8008 STALWART_RECOVERY_ADMIN="admin:$admin_secret" \
        "$1" --config /etc/stalwart/config.json &>server.log &
    server_pid=$!
    until curl -so /dev/null http://127.0.0.1:8008/; do kill -0 "$server_pid" 2>/dev/null || { server_pid=; cat server.log >&2; exit 1; }; sleep 1; done
    export STALWART_URL=http://127.0.0.1:8008 STALWART_USER=admin STALWART_PASSWORD="$admin_secret"
    "$2" apply --quiet --file "$3" >/dev/null
}
# Fails unless the running server stores every value plan.ndjson sets. The snapshot covers each type
# the plan writes, and drops its references to the types it leaves out. $1 names the store.
check_stored() {
    local planned_objects failures
    planned_objects=$(jq -r 'select(.["@type"] != "create").object' plan.ndjson | sort -u)
    stalwart-cli snapshot --quiet --include-secrets --allow-unresolved AcmeProvider,Directory,DnsServer,PublicKey,Role,Tenant --output snapshot.ndjson $planned_objects
    failures=$(jq -nr --slurpfile plan plan.ndjson --slurpfile snapshot snapshot.ndjson -f /check/check-plan.jq)
    [ -z "$failures" ] || { printf 'In %s, this Stalwart release did not store these values from plan.jq:\n%s\n' "$1" "$failures" >&2; exit 1; }
}

render_plan /check/plan.jq > plan.ndjson
apply_plan /usr/bin/stalwart stalwart-cli plan.ndjson
check_stored 'a new store'
stop_server
# build-and-publish.sh copies the server, CLI, and plan.jq of the previous image to /previous, and
# leaves it empty before the first image.
previous_files=$(ls -A /previous)
if [ -n "$previous_files" ]; then
    rm -r /var/lib/stalwart
    mkdir /var/lib/stalwart
    render_plan /previous/plan.jq > previous-plan.ndjson
    apply_plan /previous/stalwart /previous/stalwart-cli previous-plan.ndjson
    stop_server
    apply_plan /usr/bin/stalwart stalwart-cli plan.ndjson
    check_stored "the previous image's store"
fi
