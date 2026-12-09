// Serves public BagsakAni images from R2. Object names never change once
// written (the backend adds a suffix instead of overwriting), so they are
// cached for a year at the edge and on the phone, which saves farmers data.
const PUBLIC_PREFIXES = [
  'products/', 'categories/', 'reviews/', 'profiles/', 'shops/', 'shop_banners/', 'commodities/',
];

export async function onRequest({ request, env, params }) {
  if (request.method !== 'GET' && request.method !== 'HEAD') {
    return new Response('Method not allowed', { status: 405, headers: { Allow: 'GET, HEAD' } });
  }
  const key = (params.path || []).map(decodeURIComponent).join('/');
  if (!key) return env.ASSETS.fetch(request);
  if (key.includes('..') || !PUBLIC_PREFIXES.some((p) => key.startsWith(p))) {
    return new Response('Not found', { status: 404 });
  }
  const wantsRange = request.headers.has('range');
  const object = await env.MEDIA.get(key, wantsRange
    ? { onlyIf: request.headers, range: request.headers }
    : { onlyIf: request.headers });
  if (object === null) return new Response('Not found', { status: 404 });

  const headers = new Headers();
  object.writeHttpMetadata(headers);
  headers.set('etag', object.httpEtag);
  headers.set('Cache-Control', 'public, max-age=31536000, immutable');
  headers.set('X-Content-Type-Options', 'nosniff');
  headers.set('Access-Control-Allow-Origin', '*');
  if (!('body' in object)) return new Response(null, { status: 304, headers });
  if (wantsRange && object.range) {
    const { offset = 0, length } = object.range;
    headers.set('Content-Range', `bytes ${offset}-${offset + length - 1}/${object.size}`);
    return new Response(request.method === 'HEAD' ? null : object.body, { status: 206, headers });
  }
  return new Response(request.method === 'HEAD' ? null : object.body, { headers });
}
