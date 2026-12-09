#!/usr/bin/env bash
# Switches on the SmartPath Women <-> BagsakAni link in one step.
# Run it yourself in Terminal:   bash ~/bagsakani/deploy_cf/link_women.sh
#
# 1. Makes a new shared key and saves it in SmartPath Women: GitHub secret
#    BAGSAKANI_KEY on sptechcorp/smartpath-women, then the "bagsakani-key"
#    task of its Supabase admin workflow copies it into the edge function
#    (this Mac's Supabase login cannot reach the Women project).
# 2. Saves the same key in BagsakAni's server (Cloudflare secret
#    WOMEN_BAGSAKANI_KEY on the Worker bagsakani-api).
# 3. Restarts BagsakAni's server so it reads the key (re-tags the running
#    image: a new image starts with the settings saved before it).
# The key is never printed, written to a file, copied to the clipboard or
# kept in shell history. Running it again makes a new key on both sides.
set -euo pipefail
cd "$(dirname "$0")"
CF_HOME="$HOME/.cf-sptech"
export DOCKER_HOST="unix://$HOME/.colima/default/docker.sock"
T="$(gh auth token --user sptechcorp 2>/dev/null || true)"
[ -n "$T" ] || { echo "GitHub login sptechcorp not found (gh auth login)."; exit 1; }
docker info >/dev/null 2>&1 || { echo "Start colima first:  colima start"; exit 1; }

K="$(openssl rand -base64 36 | tr -d '/+=\n' | cut -c1-40)"
printf '%s' "$K" | GH_TOKEN="$T" gh secret set BAGSAKANI_KEY -R sptechcorp/smartpath-women >/dev/null
GH_TOKEN="$T" gh workflow run supabase-admin.yml -R sptechcorp/smartpath-women --ref main -f task=bagsakani-key >/dev/null
sleep 8
RUN="$(GH_TOKEN="$T" gh run list -R sptechcorp/smartpath-women -w supabase-admin.yml -L 1 --json databaseId --jq '.[0].databaseId')"
GH_TOKEN="$T" gh run watch "$RUN" -R sptechcorp/smartpath-women --exit-status >/dev/null \
  || { unset K; echo "Women did not take the key (GitHub run $RUN). Nothing changed on BagsakAni."; exit 1; }
echo "1/3 Saved the key in SmartPath Women."
printf '%s' "$K" | HOME="$CF_HOME" npx wrangler secret put WOMEN_BAGSAKANI_KEY >/dev/null
unset K
echo "2/3 Saved the key in BagsakAni's server."

CUR="$(grep -oE 'bagsakani-api:v[0-9]+' wrangler.jsonc | head -1 | cut -d: -f2)"
NEW="v$(date +%Y%m%d%H%M)"
REG="registry.cloudflare.com/44842ed2d7fc72e97d94d9cd0c6bacfd/bagsakani-api"
docker image inspect "bagsakani-api:$CUR" >/dev/null 2>&1 || docker pull "$REG:$CUR" >/dev/null
docker image inspect "bagsakani-api:$CUR" >/dev/null 2>&1 || docker tag "$REG:$CUR" "bagsakani-api:$CUR"
docker tag "bagsakani-api:$CUR" "bagsakani-api:$NEW"
HOME="$CF_HOME" npx wrangler containers push "bagsakani-api:$NEW" >/dev/null
sed -i '' "s#bagsakani-api:$CUR\"#bagsakani-api:$NEW\"#" wrangler.jsonc
HOME="$CF_HOME" npx wrangler deploy >/dev/null
echo "3/3 Restarted BagsakAni's server ($NEW). It takes about 2 minutes to come back."
echo "Then tell Claude 'linked' so it can check both sides."
