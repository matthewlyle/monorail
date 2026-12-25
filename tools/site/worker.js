// Cloudflare always sends a whole file, and Safari only plays a video it can ask for in parts.
export default {
  async fetch(request, env) {
    const asked = /^bytes=(\d*)-(\d*)$/.exec(request.headers.get('range') ?? '');
    const file = await env.ASSETS.fetch(request);
    const headers = new Headers(file.headers);
    headers.set('accept-ranges', 'bytes');
    if (!asked || !(asked[1] || asked[2]) || request.method !== 'GET' || file.status !== 200) return new Response(file.body, { status: file.status, headers });

    const all = await file.arrayBuffer(), size = all.byteLength;
    const from = asked[1] ? +asked[1] : Math.max(0, size - asked[2]);
    const to = asked[1] && asked[2] ? Math.min(+asked[2], size - 1) : size - 1;
    if (from > to) return new Response(null, { status: 416, headers: { 'content-range': `bytes */${size}` } });
    headers.set('content-range', `bytes ${from}-${to}/${size}`);
    headers.set('content-length', to - from + 1);
    return new Response(new Uint8Array(all, from, to - from + 1), { status: 206, headers });
  },
};
