// One-off: removes the fake test copy (id 0000000000000000) sent while setting the server up.
// Takes no input and touches nothing else. Deleted again right after it has run.
import { pipeline, day } from '../lib/redis.js';

const TEST_ID = '0000000000000000';

export default async function handler(req, res) {
  const days = Array.from({ length: 30 }, (_, i) => day(i));
  const results = await pipeline([
    ...days.map((d) => ['SREM', `active:${d}`, TEST_ID]),
    ['HDEL', 'first', TEST_ID],
    ['HDEL', 'last', TEST_ID],
    ['HDEL', 'version', TEST_ID],
  ]);
  const removedFromDays = results.slice(0, days.length).reduce((n, r) => n + (r || 0), 0);
  res.status(200).json({ removedFromDays, first: results[days.length], last: results[days.length + 1], version: results[days.length + 2] });
}
