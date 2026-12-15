// Upstash Redis over its REST API, with no dependencies. The Vercel Marketplace integration sets
// KV_REST_API_URL and KV_REST_API_TOKEN (older ones UPSTASH_REDIS_REST_URL and _TOKEN).
const url = process.env.KV_REST_API_URL || process.env.UPSTASH_REDIS_REST_URL;
const token = process.env.KV_REST_API_TOKEN || process.env.UPSTASH_REDIS_REST_TOKEN;

export const hasRedis = Boolean(url && token);

/** Runs several commands in one round trip and returns their results in order. */
export async function pipeline(commands) {
  if (!hasRedis) return commands.map(() => null);
  const response = await fetch(`${url}/pipeline`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(commands),
  });
  if (!response.ok) throw new Error(`redis ${response.status}`);
  const replies = await response.json();
  // A failed command comes back as null so one bad key cannot take a page down, but it is logged
  // (the command's name and Redis's message, never its arguments), or a failure looks like no data.
  replies.forEach((r, i) => { if (r.error) console.error(`redis ${commands[i][0]}: ${r.error}`); });
  return replies.map((r) => (r.error ? null : r.result));
}

/** Today as YYYY-MM-DD in UTC, or `daysAgo` days before it. */
export function day(daysAgo = 0) {
  return new Date(Date.now() - daysAgo * 86400000).toISOString().slice(0, 10);
}
