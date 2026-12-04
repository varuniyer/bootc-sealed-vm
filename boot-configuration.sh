#!/usr/bin/env bash
set -euo pipefail

fetch_parameter=/opt/scripts/fetch-parameter.sh
# An empty key lists the VM's Parameter Store keys.
keys=$($fetch_parameter '')
# remove-boot-secrets.sh removes pending-secrets from Parameter Store once a boot finished, so each
# boot stores the pending secrets and then reads only the secret store. A key that pending-secrets
# lacks keeps its stored value, and the sync keeps the stored values after a reboot.
if grep -qx pending-secrets <<< "$keys"; then
    pending_secrets=$($fetch_parameter pending-secrets)
    jq -r 'keys[]' <<< "$pending_secrets" | while read -r key; do
        jq -j --arg key "$key" '.[$key]' <<< "$pending_secrets" > "$STATE_DIRECTORY/$key.new"
        mv "$STATE_DIRECTORY/$key.new" "$STATE_DIRECTORY/$key"
    done
    sync -f "$STATE_DIRECTORY"
fi

# caddy.service loads this file with EnvironmentFile=, and Caddy fills the Caddyfile's {$VAR}
# placeholders from that environment. Caddy separates site addresses with spaces.
domain=$($fetch_parameter domain)
acme_email=$($fetch_parameter acme-email)
website_alias_domains=$($fetch_parameter website-alias-domains)
printf 'DOMAIN=%s\nACME_EMAIL=%s\nWEBSITE_ALIAS_DOMAINS=%s\n' "$domain" "$acme_email" "${website_alias_domains//,/ }" > /run/caddy/environment

mkdir -p /run/caddy/mta-sts/.well-known
$fetch_parameter mta-sts-policy > /run/caddy/mta-sts/.well-known/mta-sts.txt

# stalwart-apply.sh applies the plan rendered here, and Stalwart reads its DKIM and Web Push keys,
# its relay password, and its tailnet certificate from the files the plan names.
mail_alias_domains=$($fetch_parameter mail-alias-domains)
mail_user=$($fetch_parameter mail-user)
dkim_selector=$($fetch_parameter dkim-selector)
jq -nc --arg domain "$domain" --arg mail_alias_domains "$mail_alias_domains" --arg acme_email "$acme_email" --arg dkim_selector "$dkim_selector" \
    --arg mail_user "$mail_user" --rawfile mail_password_hash "$STATE_DIRECTORY/mail-password-hash" -f /usr/share/stalwart/plan.jq > /run/stalwart/plan.ndjson
cp "$STATE_DIRECTORY/dkim-key" "$STATE_DIRECTORY/web-push-key" "$STATE_DIRECTORY/relay-password" /run/stalwart/
# Tailnet clients reach Stalwart and PostgreSQL through tailscale serve under the node's MagicDNS
# name, and they trust only the tailnet CA, which provision.sh makes. Each boot issues both servers
# a certificate for a key made for that boot, so the CA key stays in the secret store.
tailnet_dns_name=$($fetch_parameter tailnet-dns-name)
magicdns_name=bootc-sealed-vm.$tailnet_dns_name
tailnet_ca_certificate=$($fetch_parameter tailnet-ca-certificate)
# Each server reads its key through its group, which the directory's setgid bit gives the files, and
# openssl writes a key with mode 0600. The certificate lasts under Apple's 825-day limit.
issue_tailnet_certificate() {
    openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$1/tailnet-key"
    chmod 0640 "$1/tailnet-key"
    openssl x509 -new -force_pubkey "$1/tailnet-key" -subj "/CN=$magicdns_name" -CA <(printf '%s' "$tailnet_ca_certificate") -CAkey "$STATE_DIRECTORY/tailnet-ca-key" -days 397 \
        -extfile <(printf 'subjectAltName=DNS:%s\nbasicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=serverAuth\n' "$magicdns_name") -out "$1/tailnet-certificate"
}
issue_tailnet_certificate /run/stalwart
issue_tailnet_certificate /run/postgresql-tls
printf 'STALWART_PUBLIC_URL=https://%s\n' "$magicdns_name" > /run/stalwart/environment

# containers/policy.json accepts image updates only when signed by this key.
$fetch_parameter image-public-key > /etc/pki/containers/image.pub

if [ ! -d "$PGDATA" ]; then
    $fetch_parameter postgresql-experiments-password-hash > "$RUNTIME_DIRECTORY/postgresql-experiments-password-hash"
fi
