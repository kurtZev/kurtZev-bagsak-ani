#!/usr/bin/env bash
# Links BagsakAni to SmartPath Delivery with NO key shown to anyone.
#   bash ~/bagsakani/deploy_cf/link_delivery_auto.sh
#
# 1. Makes a new app key (spd_...) and webhook secret on this Mac.
# 2. SmartPath Delivery gets only the key's prefix + SHA-256 (workflow inputs)
#    and the webhook secret (a short-lived GitHub secret, deleted afterwards),
#    through its "Link an app" workflow (migration 39). BagsakAni is set to send
#    its farm jobs to groups / own-vehicle seats, and SmartPath Women's groups to
#    take other apps' jobs (owner 2026-12-10).
# 3. Saves the key and webhook secret as Cloudflare secrets on bagsakani-api and
#    restarts the server so it reads them.
# Nothing is printed, written to a file, copied to the clipboard or kept in
# history. Running it again makes a new key; the old one stops working.
set -euo pipefail
cd "$(dirname "$0")"
CF_HOME="$HOME/.cf-sptech"
REPO=sptechcorp/smartpath-delivery
export DOCKER_HOST="unix://$HOME/.colima/default/docker.sock"
T="$(gh auth token --user sptechcorp 2>/dev/null || true)"
[ -n "$T" ] || { echo "GitHub login sptechcorp not found (gh auth login)."; exit 1; }
docker info >/dev/null 2>&1 || { echo "Start colima first:  colima start"; exit 1; }

P="$(openssl rand -hex 4)"
K="spd_${P}_$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=\n')"
W="whsec_$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=\n')"
H="$(printf '%s' "$K" | shasum -a 256 | cut -c1-64)"

printf '%s' "$W" | GH_TOKEN="$T" gh secret set LINK_APP_WEBHOOK_SECRET -R "$REPO" >/dev/null
BEFORE="$(GH_TOKEN="$T" gh run list -R "$REPO" -w link-app.yml -L 1 --json databaseId --jq '.[0].databaseId // 0')"
GH_TOKEN="$T" gh workflow run link-app.yml -R "$REPO" --ref main \
  -f name=BagsakAni -f slug=bagsakani \
  -f webhook_url=https://bagsakani-api.smartpathtech.app/api/delivery/webhook/ \
  -f key_prefix="$P" -f key_hash="$H" -f routes_to_groups=true -f takes_other_apps=smartpath-women >/dev/null
RUN=""
for i in $(seq 1 30); do
  sleep 4
  RUN="$(GH_TOKEN="$T" gh run list -R "$REPO" -w link-app.yml -L 1 --json databaseId --jq '.[0].databaseId // 0')"
  [ "$RUN" != "$BEFORE" ] && [ "$RUN" != "0" ] && break
done
OK=1
GH_TOKEN="$T" gh run watch "$RUN" -R "$REPO" --exit-status >/dev/null 2>&1 || OK=0
GH_TOKEN="$T" gh secret delete LINK_APP_WEBHOOK_SECRET -R "$REPO" >/dev/null 2>&1 || true
if [ "$OK" != 1 ]; then
  unset K W; echo "SmartPath Delivery did not link BagsakAni (GitHub run $RUN). Nothing changed on BagsakAni."; exit 1
fi
echo "1/3 SmartPath Delivery knows BagsakAni (key fingerprint only)."

printf '%s' "$K" | HOME="$CF_HOME" npx wrangler secret put BAGSAKANI_DELIVERY_KEY >/dev/null
printf '%s' "$W" | HOME="$CF_HOME" npx wrangler secret put BAGSAKANI_DELIVERY_WEBHOOK_SECRET >/dev/null
unset K W
echo "2/3 Saved the key and webhook secret in BagsakAni's server."

CUR="$(grep -oE 'bagsakani-api:v[0-9]+' wrangler.jsonc | head -1 | cut -d: -f2)"
NEW="v$(date +%Y%m%d%H%M)"
[ "$NEW" = "$CUR" ] && NEW="${NEW}1"
REG="registry.cloudflare.com/44842ed2d7fc72e97d94d9cd0c6bacfd/bagsakani-api"
docker image inspect "bagsakani-api:$CUR" >/dev/null 2>&1 || docker pull "$REG:$CUR" >/dev/null
docker image inspect "bagsakani-api:$CUR" >/dev/null 2>&1 || docker tag "$REG:$CUR" "bagsakani-api:$CUR"
docker tag "bagsakani-api:$CUR" "bagsakani-api:$NEW"
HOME="$CF_HOME" npx wrangler containers push "bagsakani-api:$NEW" >/dev/null
sed -i '' "s#bagsakani-api:$CUR\"#bagsakani-api:$NEW\"#" wrangler.jsonc
HOME="$CF_HOME" npx wrangler deploy >/dev/null
echo "3/3 Restarted BagsakAni's server ($NEW). It takes about 2 minutes to come back."
