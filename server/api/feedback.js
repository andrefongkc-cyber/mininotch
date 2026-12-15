// Feedback sent from the app's Send Feedback window. Kept in the same database, newest first,
// at most a thousand. The sender's address is never stored: it is hashed with a secret, only to
// stop one address sending more than twenty a day.
import { createHash } from 'node:crypto';
import { pipeline, day } from '../lib/redis.js';

const clip = (value, max) => (typeof value === 'string' ? value.trim().slice(0, max) : '');

export default async function handler(req, res) {
  if (req.method !== 'POST') {
    res.status(405).json({ ok: false });
    return;
  }
  const body = typeof req.body === 'object' && req.body ? req.body : {};
  const message = clip(body.message, 5000);
  if (!message) {
    res.status(400).json({ ok: false, error: 'empty' });
    return;
  }
  const ip = String(req.headers['x-forwarded-for'] || '').split(',')[0].trim();
  const who = createHash('sha256').update(`${process.env.FEEDBACK_SALT || 'mininotch'}:${ip}`).digest('hex').slice(0, 16);
  const limitKey = `feedback-limit:${day()}:${who}`;
  const [count] = await pipeline([['INCR', limitKey], ['EXPIRE', limitKey, '86400']]);
  if (count !== null && count > 20) {
    res.status(429).json({ ok: false, error: 'too many' });
    return;
  }
  const entry = {
    at: new Date().toISOString(),
    message,
    email: clip(body.email, 200),
    version: clip(body.version, 20),
    macos: clip(body.macos, 60),
  };
  await pipeline([['LPUSH', 'feedback', JSON.stringify(entry)], ['LTRIM', 'feedback', '0', '999']]);
  res.status(200).json({ ok: true });
}
