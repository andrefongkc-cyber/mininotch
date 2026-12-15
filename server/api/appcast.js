// The update feed. Every installed copy fetches this when it checks for updates, with two values
// Sparkle adds to the address: `id`, a random number the copy made up on its first launch (nothing
// about the person or the Mac), and `v`, its version. They are counted, then the real feed is
// returned, read from the repository, so a release changes nothing here.
import { pipeline, day, hasRedis } from '../lib/redis.js';

const FEED = 'https://raw.githubusercontent.com/andrefongkc-cyber/mininotch/main/appcast.xml';
const KEEP_DAYS = 400;

export default async function handler(req, res) {
  const id = String(req.query.id || '');
  const v = String(req.query.v || '');
  if (/^[0-9a-f]{16}$/.test(id) && /^[0-9][0-9.]{0,15}$/.test(v)) {
    const today = day();
    try {
      const [added] = await pipeline([
        ['SADD', `active:${today}`, id],
        ['EXPIRE', `active:${today}`, String(KEEP_DAYS * 86400)],
        ['HSETNX', 'first', id, today],
        ['HSET', 'last', id, today],
        ['HSET', 'version', id, v],
        // The moment, for the stats page's times of day. A copy first seen before these existed
        // gets its first moment the next time it checks.
        ['HSETNX', 'firstAt', id, new Date().toISOString()],
        ['HSET', 'lastAt', id, new Date().toISOString()],
      ]);
      // The version and whether this copy is new today, never the copy's number.
      console.log(`counted v=${v} newToday=${added === 1}`);
    } catch (error) {
      // Counting must never stop an update, but a failure is logged, or it looks like no copies.
      console.error(`counting failed: ${error.message}`);
    }
  } else if (req.query.id || req.query.v) {
    console.log('not counted: id or v malformed');
  }
  if (!hasRedis) console.error('counting off: no KV_REST_API_URL / KV_REST_API_TOKEN');

  const feed = await fetch(FEED, { cache: 'no-store' });
  if (!feed.ok) {
    res.status(502).send('feed unavailable');
    return;
  }
  res.setHeader('Content-Type', 'application/xml; charset=utf-8');
  // Never cached at the edge: a cached answer is a check nobody counted.
  res.setHeader('Cache-Control', 'no-store');
  res.status(200).send(await feed.text());
}
