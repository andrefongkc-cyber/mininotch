// The numbers, for the person who owns this: copies active today, this week and this month, new
// copies, every copy ever seen, versions in use, and feedback. Behind the STATS_PASSWORD secret
// (any user name).
import { pipeline, day, hasRedis } from '../lib/redis.js';

const escape = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);

function authorised(req) {
  const password = process.env.STATS_PASSWORD;
  if (!password) return false;
  const header = String(req.headers.authorization || '');
  if (!header.startsWith('Basic ')) return false;
  const decoded = Buffer.from(header.slice(6), 'base64').toString();
  return decoded.slice(decoded.indexOf(':') + 1) === password;
}

const pairs = (flat) => {
  const out = {};
  for (let i = 0; flat && i < flat.length; i += 2) out[flat[i]] = flat[i + 1];
  return out;
};

export default async function handler(req, res) {
  if (!authorised(req)) {
    res.setHeader('WWW-Authenticate', 'Basic realm="MiniNotch stats"');
    res.status(401).send('Password needed');
    return;
  }
  if (!hasRedis) {
    res.status(200).send('No database connected yet.');
    return;
  }
  // A name for a copy, typed on this page. Only ever stored here, behind the password; the app
  // never sends one. An empty name removes it.
  if (req.method === 'POST') {
    const body = req.body || {};
    const id = String(body.id || '');
    const name = String(body.name || '').trim().slice(0, 60);
    if (/^[0-9a-f]{16}$/.test(id)) {
      await pipeline([name ? ['HSET', 'names', id, name] : ['HDEL', 'names', id]]);
    }
    res.setHeader('Location', '/stats#copies');
    res.status(303).end();
    return;
  }
  const days = Array.from({ length: 30 }, (_, i) => day(i));
  const [firstAtRaw, lastAtRaw, names, first, last, version, feedback, ...actives] = await pipeline([
    ['HGETALL', 'firstAt'],
    ['HGETALL', 'lastAt'],
    ['HGETALL', 'names'],
    ['HGETALL', 'first'],
    ['HGETALL', 'last'],
    ['HGETALL', 'version'],
    ['LRANGE', 'feedback', '0', '199'],
    ...days.map((d) => ['SMEMBERS', `active:${d}`]),
  ]);
  const firstSeen = pairs(first);
  const lastSeen = pairs(last);
  const versions = pairs(version);
  const named = pairs(names);
  const firstAt = pairs(firstAtRaw);
  const lastAt = pairs(lastAtRaw);
  // A moment shown in the reader's own time zone by the script at the foot of the page; a copy
  // from before moments were kept has only its UTC day.
  const when = (iso, dayOnly) => (iso ? `<time datetime="${escape(iso)}">${escape(iso.slice(0, 16).replace('T', ' '))} UTC</time>` : (dayOnly ? `<span class="dim">${escape(dayOnly)} UTC, no time</span>` : ''));
  const union = (n) => new Set(actives.slice(0, n).flatMap((s) => s || []));
  const today = union(1).size;
  const week = union(7).size;
  const month = union(30);
  const total = Object.keys(firstSeen).length;
  const newSince = (n) => Object.values(firstSeen).filter((d) => d >= day(n - 1)).length;
  const keptAWeek = Object.keys(firstSeen).filter((id) => {
    const start = Date.parse(firstSeen[id]);
    return Date.parse(lastSeen[id] || firstSeen[id]) - start >= 7 * 86400000;
  }).length;
  const versionCounts = {};
  for (const id of month) versionCounts[versions[id] || '?'] = (versionCounts[versions[id] || '?'] || 0) + 1;
  // The admin panel in a development copy of the app reads the same numbers as JSON.
  if (req.query.format === 'json') {
    res.setHeader('Cache-Control', 'no-store');
    res.status(200).json({
      today, week, month: month.size, total, newThisWeek: newSince(7), keptAWeek,
      versions: versionCounts,
      daily: days.slice(0, 14).map((d, i) => ({ day: d, active: (actives[i] || []).length, new: Object.values(firstSeen).filter((f) => f === d).length })),
      feedback: (feedback || []).length,
      copies: Object.keys(firstSeen).map((id) => ({ id, name: named[id] || null, version: versions[id] || null, first: firstSeen[id], last: lastSeen[id] || firstSeen[id], firstAt: firstAt[id] || null, lastAt: lastAt[id] || null })),
    });
    return;
  }
  const versionRows = Object.entries(versionCounts)
    .sort((a, b) => b[0].localeCompare(a[0], undefined, { numeric: true }))
    .map(([v, n]) => `<tr><td>${escape(v)}</td><td>${n}</td></tr>`).join('');
  const dailyRows = days.slice(0, 14)
    .map((d, i) => `<tr><td>${d}</td><td>${(actives[i] || []).length}</td><td>${Object.values(firstSeen).filter((f) => f === d).length}</td></tr>`).join('');
  // Every copy ever seen, most recently active first, each with a name box.
  const copyRows = Object.keys(firstSeen)
    .sort((a, b) => (lastAt[b] || lastSeen[b] || '').localeCompare(lastAt[a] || lastSeen[a] || '') || firstSeen[b].localeCompare(firstSeen[a]))
    .map((id) => `<tr><td><form method="post" action="/stats"><input type="hidden" name="id" value="${id}"><input name="name" value="${escape(named[id] || '')}" placeholder="Name…" maxlength="60" onchange="this.form.submit()"></form></td>`
      + `<td class="mono">${id}</td><td>${escape(versions[id] || '?')}</td><td>${when(firstAt[id], firstSeen[id])}</td><td>${when(lastAt[id], lastSeen[id] || firstSeen[id])}</td></tr>`).join('');
  const notes = (feedback || []).map((raw) => {
    let f;
    try { f = JSON.parse(raw); } catch { return ''; }
    const meta = [when(f.at), f.version && `MiniNotch ${f.version}`, f.macos, f.email].filter(Boolean).map((part, i) => (i === 0 ? part : escape(part))).join(' · ');
    return `<div class="note"><div class="meta">${meta}</div><div>${escape(f.message).replace(/\n/g, '<br>')}</div></div>`;
  }).join('') || '<p class="dim">No feedback yet.</p>';

  res.setHeader('Cache-Control', 'no-store');
  res.setHeader('Content-Type', 'text/html; charset=utf-8');
  res.status(200).send(`<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>MiniNotch stats</title>
<style>
body{font:15px -apple-system,system-ui,sans-serif;max-width:760px;margin:40px auto;padding:0 20px;background:#0b0b0c;color:#eee}
h1{font-size:22px}h2{font-size:15px;margin-top:32px;color:#aaa;text-transform:uppercase;letter-spacing:.06em}
.grid{display:grid;grid-template-columns:repeat(3,1fr);gap:12px}.tile{background:#18181b;border-radius:12px;padding:14px}
.tile b{display:block;font-size:28px}.tile span{color:#999;font-size:13px}
table{border-collapse:collapse;width:100%}td{padding:6px 0;border-bottom:1px solid #222}td:last-child,td:nth-child(2){text-align:right}
.copies td{text-align:left!important;padding-right:14px}.copies td:last-child{padding-right:0}
.copies input[name=name]{background:#18181b;border:1px solid #2a2a2e;border-radius:6px;color:#eee;font:inherit;padding:4px 8px;width:140px}
.mono{font-family:ui-monospace,Menlo,monospace;font-size:13px;color:#aaa}
.note{background:#18181b;border-radius:12px;padding:12px 14px;margin:10px 0}.meta{color:#999;font-size:12px;margin-bottom:6px}.dim{color:#777}
</style>
<h1>MiniNotch</h1>
<div class="grid">
<div class="tile"><b>${today}</b><span>active today</span></div>
<div class="tile"><b>${week}</b><span>active this week</span></div>
<div class="tile"><b>${month.size}</b><span>active in 30 days</span></div>
<div class="tile"><b>${newSince(7)}</b><span>new this week</span></div>
<div class="tile"><b>${total}</b><span>copies ever seen</span></div>
<div class="tile"><b>${keptAWeek}</b><span>still in use a week after first seen</span></div>
</div>
<h2>Versions (active in 30 days)</h2><table>${versionRows || '<tr><td class="dim">None yet</td></tr>'}</table>
<h2 id="copies">Copies</h2>
<table class="copies"><tr><td class="dim">Name</td><td class="dim">Copy</td><td class="dim">Version</td><td class="dim">First seen</td><td class="dim">Last seen</td></tr>${copyRows || '<tr><td class="dim">None yet</td></tr>'}</table>
<p class="dim">Type a name and press Return to save it. Names are kept only here.</p>
<h2>Last 14 days</h2><table><tr><td class="dim">Day</td><td class="dim">Active</td><td class="dim">New</td></tr>${dailyRows}</table>
<h2>Feedback</h2>${notes}
<p class="dim">Times are in your time zone; the day tables are UTC days. A copy counts once a day however often it checks.</p>
<script>
for (const t of document.querySelectorAll('time[datetime]')) {
  const d = new Date(t.dateTime);
  if (!isNaN(d)) t.textContent = d.toLocaleString(undefined, { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
}
</script>`);
}
