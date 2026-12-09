// BagsakAni backend on Cloudflare Containers.
// One Django container (daphne, HTTP + WebSocket chat) behind this Worker.
// Every string binding (vars + secrets) is handed to the container as an
// environment variable, so Django reads them exactly as it did on Render.
import { Container, getContainer } from '@cloudflare/containers';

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
}

const backend = (env) => getContainer(env.BACKEND, 'main');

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
    return backend(env).fetch(request);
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
