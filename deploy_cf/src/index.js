// BagsakAni backend on Cloudflare Containers.
// One Django container (daphne, HTTP + WebSocket chat) behind this Worker.
// Every string binding (vars + secrets) is handed to the container as an
// environment variable, so Django reads them exactly as it did on Render.
import { Container } from '@cloudflare/containers';

export class Backend extends Container {
  defaultPort = 8080;
  // Sleep after 15 quiet minutes; the next request wakes it (a few seconds).
  sleepAfter = '15m';
  enableInternet = true;

  constructor(ctx, env) {
    super(ctx, env);
    this.envVars = Object.fromEntries(
      Object.entries(env).filter(([, value]) => typeof value === 'string'),
    );
  }

  // A freshly deployed or woken copy updates the database before it listens
  // (deploy/container_start.sh), which can take longer than the library's
  // 20-second wait: the first requests after a deploy failed with "Failed to
  // start container" (measured 2026-12-10: 30 s, then 500). Wait up to 90 s.
  async fetch(request) {
    const state = await this.getState();
    if (!this.container.running || state.status !== 'healthy') {
      try {
        await this.startAndWaitForPorts(this.defaultPort, {
          abort: request.signal,
          portReadyTimeoutMS: 90_000,
        });
      } catch {
        // Fall through: super.fetch() tries once more and reports the error.
      }
    }
    return super.fetch(request);
  }
}

// Which copy serves. A Durable Object, and the container started for it,
// are placed when the name is first used; the hint asks for Southeast Asia,
// next to the database (Supabase ap-southeast-1). See where a copy runs with
// `wrangler containers instances <app id>` (LOCATION column).
const PLACEMENT = { locationHint: 'apac-se' };
const MAIN = 'sg-main-3';
const named = (env, name) => env.BACKEND.get(env.BACKEND.idFromName(name), PLACEMENT);
const backend = (env) => named(env, MAIN);

// Live chat (WebSocket + its REST calls) and timed jobs always use MAIN:
// without Redis, a chat message only reaches people connected to the same
// copy. Everything else may spread over BACKEND_INSTANCES copies (default 1,
// i.e. exactly as before). Raise it together with max_instances in
// wrangler.jsonc.
const PINNED = ['/ws/', '/api/chat/'];
const backendFor = (env, pathname) => {
  const copies = Math.max(1, parseInt(env.BACKEND_INSTANCES || '1', 10) || 1);
  if (copies === 1 || PINNED.some((p) => pathname.startsWith(p))) return backend(env);
  const pick = Math.floor(Math.random() * copies);
  return named(env, pick === 0 ? MAIN : `sg-web-${pick}`);
};

// Cron expression (UTC) -> Django job in config/cron.py.
const SCHEDULE = {
  '0 2,7 * * *': 'fetch-prices',          // 10:00 and 15:00 Manila (DA posts mid-morning)
  '0 3 * * 1': 'fetch-prices-psa',        // Monday 11:00 Manila, PSA farmgate (monthly data)
  '15 * * * *': 'escalate-verifications', // hourly
  '*/10 * * * *': 'run-matching',         // also releases expired holds
};

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    // Timed jobs are only ever started by scheduled() below.
    if (url.pathname.startsWith('/internal/')) {
      return new Response('Not found', { status: 404 });
    }
    return backendFor(env, url.pathname).fetch(request);
  },

  async scheduled(event, env, ctx) {
    const job = SCHEDULE[event.cron];
    if (!job) return;
    const jobs = job === 'run-matching' ? ['run-matching', 'release-holds'] : [job];
    for (const name of jobs) {
      const response = await backend(env).fetch(
        new Request(`https://container/internal/cron/${name}/`, {
          method: 'POST',
          headers: { 'X-Cron-Secret': env.CRON_SECRET || '', 'X-Forwarded-Proto': 'https' },
        }),
      );
      console.log(`cron ${name}: ${response.status} ${await response.text()}`);
    }
  },
};
