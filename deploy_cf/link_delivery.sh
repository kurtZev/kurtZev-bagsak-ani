#!/usr/bin/env bash
# Connects BagsakAni to SmartPath Delivery (one Delivery website for all
# subscribers). Run it yourself in Terminal:
#   bash ~/bagsakani/deploy_cf/link_delivery.sh
#
# Before running: in SmartPath Delivery Admin (https://delivery.smartpathtech.app/admin/)
# open Apps > Add app: name "BagsakAni", slug "bagsakani", webhook address
#   https://bagsakani-api.smartpathtech.app/api/delivery/webhook/
# Admin shows the app key (spd_...) and the webhook secret ONCE. Keep that page
# open; this script asks you to paste each one (nothing shows while you paste).
#
# It saves both as Cloudflare secrets on the Worker bagsakani-api and restarts
# BagsakAni's server so it reads them. Nothing is printed, written to a file or
# kept in shell history.
set -euo pipefail
cd "$(dirname "$0")"
CF_HOME="$HOME/.cf-sptech"
export DOCKER_HOST="unix://$HOME/.colima/default/docker.sock"
docker info >/dev/null 2>&1 || { echo "Start colima first:  colima start"; exit 1; }

read -r -s -p "Paste the BagsakAni app key from Delivery Admin (spd_...), then Enter: " K; echo
case "$K" in spd_*) ;; *) unset K; echo "That does not look like an app key (it starts with spd_). Nothing changed."; exit 1 ;; esac
read -r -s -p "Paste the webhook secret from the same page, then Enter: " W; echo
[ "${#W}" -ge 16 ] || { unset K W; echo "That webhook secret looks too short. Nothing changed."; exit 1; }

printf '%s' "$K" | HOME="$CF_HOME" npx wrangler secret put BAGSAKANI_DELIVERY_KEY >/dev/null
printf '%s' "$W" | HOME="$CF_HOME" npx wrangler secret put BAGSAKANI_DELIVERY_WEBHOOK_SECRET >/dev/null
unset K W
echo "1/2 Saved the key and webhook secret in BagsakAni's server."

CUR="$(grep -oE 'bagsakani-api:v[0-9]+' wrangler.jsonc | head -1 | cut -d: -f2)"
NEW="v$(date +%Y%m%d%H%M)"
REG="registry.cloudflare.com/44842ed2d7fc72e97d94d9cd0c6bacfd/bagsakani-api"
docker image inspect "bagsakani-api:$CUR" >/dev/null 2>&1 || docker pull "$REG:$CUR" >/dev/null
docker image inspect "bagsakani-api:$CUR" >/dev/null 2>&1 || docker tag "$REG:$CUR" "bagsakani-api:$CUR"
docker tag "bagsakani-api:$CUR" "bagsakani-api:$NEW"
HOME="$CF_HOME" npx wrangler containers push "bagsakani-api:$NEW" >/dev/null
sed -i '' "s#bagsakani-api:$CUR\"#bagsakani-api:$NEW\"#" wrangler.jsonc
HOME="$CF_HOME" npx wrangler deploy >/dev/null
echo "2/2 Restarted BagsakAni's server ($NEW). It takes about 2 minutes to come back."
echo "Then tell Claude 'delivery linked' so it can check both sides."
