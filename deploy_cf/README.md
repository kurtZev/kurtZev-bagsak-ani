# BagsakAni API on Cloudflare (bagsakani-api.smartpathtech.app)

Worker `bagsakani-api` in front of a Container (Durable Object `Backend`) that
runs the Django backend from `../bagsakani_backend`.

## Deploy

```sh
export DOCKER_HOST=unix://$HOME/.colima/default/docker.sock
TAG=v$(date +%Y%m%d%H%M)
cd ../bagsakani_backend && docker build --platform linux/amd64 -t bagsakani-api:$TAG .   # no buildx on this Mac
cd ../deploy_cf && HOME=$HOME/.cf-sptech npx wrangler containers push bagsakani-api:$TAG
# put the new tag in wrangler.jsonc ("image"), then:
HOME=$HOME/.cf-sptech npx wrangler deploy
```

Container logs: Cloudflare dashboard -> Containers -> bagsakani-api-backend -> Logs.

## Check speed after a deploy (learned 2026-12-10)

Every query is a round trip to the database in Singapore, so where the
container lands decides how fast every screen is.

```sh
# LOCATION of the copy that serves (sg-main): sin / kul / cgk / bkk are near;
# kix, nrt, hkg, syd, bom are far.
HOME=$HOME/.cf-sptech npx wrangler containers instances a0352785-d21d-4e1f-b5d9-8c06575cbdb5
# db;dur per query: ~10 ms near, ~90 ms far.
curl -sD - -o /dev/null https://bagsakani-api.smartpathtech.app/api/market/rules/ | grep -i server-timing
```

If it landed far, the copy name in `src/index.js` (`MAIN`) can be changed to
a new name: the new copy is placed near Singapore (location hint) and the old
one just sleeps. City-level placement (`constraints.cities`) is not available
on this account.

## Settings

Plain settings are `vars` in `wrangler.jsonc`. Secrets go in with
`HOME=$HOME/.cf-sptech npx wrangler secret put NAME` (`set_secrets.sh`), typed
at the prompt, never in a file or chat.

## App sign-in (Supabase Auth)

The apps sign in with Supabase Auth (email + password, Google) on web,
Android and iOS, then exchange the Supabase access token once at
`POST /api/auth/supabase/` for the API's own session.

- Needs the var `SUPABASE_URL = https://hobfqgwsycffglgiqzin.supabase.co`
  (project "BagsakAni"). Without it the endpoint answers 503.
- No Supabase secret is needed: tokens are checked against the project's
  public keys at `$SUPABASE_URL/auth/v1/.well-known/jwks.json`. Only ES256 /
  RS256 tokens are accepted, so the project must use the new asymmetric JWT
  signing keys (Supabase -> Project Settings -> JWT Keys), not the legacy
  HS256 secret.
- In Supabase Auth keep "Confirm email" on: an email that is not confirmed
  cannot create or link an account.
- The old Firebase endpoints (`/api/auth/firebase/...`) still answer when
  Firebase is configured and say 503 when it is not.
- Phone numbers are confirmed without SMS: the agriculture office presses
  "The number is theirs" on a producer case after calling, or staff tick
  "Phone verified" on the user in /admin/.


## New vars need a second restart (learned 2026-12-09)

A deploy with a new image restarts the container with the settings of the
*previous* Worker version, so vars added in the same deploy are missing inside
Django (SUPABASE_URL was empty -> every Supabase sign-in answered 503). A plain
`wrangler deploy` does not restart a running container (the 10-minute cron keeps
it awake). Fix: after a deploy that adds vars, re-tag the same image and deploy
again:

    NEW=v$(date +%Y%m%d%H%M); docker tag bagsakani-api:<current> bagsakani-api:$NEW
    HOME=~/.cf-sptech npx wrangler containers push bagsakani-api:$NEW
    # set the tag in wrangler.jsonc, then
    HOME=~/.cf-sptech npx wrangler deploy

Check: `curl -X POST .../api/auth/supabase/ -d '{"access_token":"x"}'` must answer 401, not 503.
