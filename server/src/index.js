// The friends server: people comparing their weekly donuts, with their friends and in groups.
//
// It only ever holds what each app chose to send — a display name and a few recent
// weeks of totals — never the entries themselves. Every push replaces a member's
// weeks whole, so the server is a mirror of the apps, not a second source of truth.
//
// Groups, joined with a six-character code:
//
//   POST   /api/groups                       ← { name? } → { code }
//   GET    /api/groups/:code                 → { code, name, members: [{ id, person, name, weeks, live }] }
//   PUT    /api/groups/:code                 (Bearer token of any member) ← { name }
//   PUT    /api/groups/:code/members/:id     (Bearer token) ← { name, weeks, person?, personToken? }
//   PUT    /api/groups/:code/members/:id/live (Bearer token) ← { live: { name, colorSlot, seconds } | null }
//   DELETE /api/groups/:code/members/:id     (Bearer token)
//   GET    /g/:code                          → the group as a web page
//
// People. Each app has one person id for all its friends and groups. Two people become
// friends when one enters the other's friend code; groups invite friends by person id.
//
//   PUT    /api/people/:id                   (Bearer token) ← { name, weeks }
//   PUT    /api/people/:id/live              (Bearer token) ← { live: { name, colorSlot, seconds } | null }
//   GET    /api/people/:id/friends           (Bearer token) → { friends: [{ id, name, weeks, live }], invites: [{ code, name, from }] }
//   POST   /api/people/:id/codes             (Bearer token) → { code }, a friend code good for a week
//   POST   /api/people/:id/friends           (Bearer token) ← { code } → { friend }
//   DELETE /api/people/:id/friends/:other    (Bearer token)
//   POST   /api/people/:id/connect           (Bearer token): befriends everyone you share a group with
//   POST   /api/people/:id/invites           (Bearer token) ← { group, to }
//   DELETE /api/people/:id/invites/:code     (Bearer token)
//
// The global leaderboard is gone. Its endpoints stay as empty stubs for apps from before
// 2.9.0, so they don't show an error on every push.

// Wrangler bundles .html files as plain text.
import page from './page.html';

/** No 0/O or 1/I/L, so a code read aloud or off a screen can't be mistyped. */
const ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
const CODE_LENGTH = 6;
const MAX_MEMBERS = 50;
const MAX_WEEKS = 12;
const MAX_SLICES = 60;
const MAX_NAME = 40;
const MAX_GROUP_NAME = 40;
const MAX_SLICE_NAME = 60;
/** How long a friend code works. */
const FRIEND_CODE_MS = 7 * 24 * 3600 * 1000;
const MAX_FRIENDS = 200;
/** A running timer is re-sent every minute; one not heard from in this long has died with its app. */
const LIVE_TIMEOUT_MS = 150 * 1000;

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, PUT, DELETE, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type, Authorization',
  'Access-Control-Max-Age': '86400',
};

const json = (body, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store', ...CORS },
  });
const fail = (status, error) => json({ error }, status);

export default {
  async fetch(request, env) {
    if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers: CORS });
    const path = new URL(request.url).pathname.split('/').filter(Boolean);
    try {
      return await route(request, env, path);
    } catch (e) {
      if (e instanceof BadRequest) return fail(400, e.message);
      console.error(e);
      return fail(500, 'Something went wrong on the server.');
    }
  },
};

async function route(request, env, path) {
  const method = request.method;

  if (path[0] === 'g' && path.length === 2 && method === 'GET') {
    return new Response(page, { headers: { 'Content-Type': 'text/html; charset=utf-8' } });
  }
  if (path[0] === 'api' && path[1] === 'global') return routeGlobal(request, path);
  if (path[0] === 'api' && path[1] === 'people') return routePeople(request, env, path);
  if (path[0] !== 'api' || path[1] !== 'groups') return fail(404, 'Not found.');

  if (path.length === 2 && method === 'POST') return createGroup(request, env);

  const code = normaliseCode(path[2]);
  if (!code) return fail(404, 'No group has that code.');

  if (path.length === 3 && method === 'GET') return getGroup(env, code);
  if (path.length === 3 && method === 'PUT') return renameGroup(request, env, code);
  if (path.length === 5 && path[3] === 'members') {
    const id = path[4];
    if (!/^[0-9A-Fa-f-]{36}$/.test(id)) return fail(400, 'Bad member id.');
    if (method === 'PUT') return putMember(request, env, code, id.toUpperCase());
    if (method === 'DELETE') return deleteMember(request, env, code, id.toUpperCase());
  }
  if (path.length === 6 && path[3] === 'members' && path[5] === 'live' && method === 'PUT') {
    const id = path[4];
    if (!/^[0-9A-Fa-f-]{36}$/.test(id)) return fail(400, 'Bad member id.');
    return putLive(request, env, code, id.toUpperCase());
  }
  return fail(404, 'Not found.');
}

// MARK: - The old global board

/** Answers apps from before 2.9.0 as if the board were empty, and keeps nothing. */
function routeGlobal(request, path) {
  if (path.length === 3 && request.method === 'GET') return json({ week: path[2], count: 0, top: [], me: null });
  return json({ ok: true });
}

// MARK: - People

const isID = (id) => /^[0-9A-Fa-f-]{36}$/.test(id ?? '');

async function routePeople(request, env, path) {
  const method = request.method;
  if (!isID(path[2])) return fail(400, 'Bad person id.');
  const id = path[2].toUpperCase();
  const tokenHash = await hashToken(request);
  if (!tokenHash) return fail(401, 'Missing token.');

  // Claiming an id, or updating it, needs no row yet; everything else does.
  if (path.length === 3 && method === 'PUT') return putPerson(request, env, id, tokenHash);
  const me = await env.DB.prepare('SELECT token_hash FROM people WHERE id = ?').bind(id).first();
  if (!me) return fail(404, 'Unknown person.');
  if (me.token_hash !== tokenHash) return fail(403, 'That person belongs to someone else.');

  const rest = path.slice(3);
  if (rest[0] === 'live' && rest.length === 1 && method === 'PUT') return putPersonLive(request, env, id);
  if (rest[0] === 'friends' && rest.length === 1 && method === 'GET') return getFriends(env, id);
  if (rest[0] === 'friends' && rest.length === 1 && method === 'POST') return addFriend(request, env, id);
  if (rest[0] === 'friends' && rest.length === 2 && method === 'DELETE' && isID(rest[1])) {
    const [a, b] = pair(id, rest[1].toUpperCase());
    await env.DB.prepare('DELETE FROM friendships WHERE a = ? AND b = ?').bind(a, b).run();
    return json({ ok: true });
  }
  if (rest[0] === 'codes' && rest.length === 1 && method === 'POST') return makeFriendCode(env, id);
  if (rest[0] === 'connect' && rest.length === 1 && method === 'POST') return connectGroupmates(env, id);
  if (rest[0] === 'invites' && rest.length === 1 && method === 'POST') return invite(request, env, id);
  if (rest[0] === 'invites' && rest.length === 2 && method === 'DELETE') {
    const code = normaliseCode(rest[1]);
    if (code) await env.DB.prepare('DELETE FROM invites WHERE person = ? AND group_code = ?').bind(id, code).run();
    return json({ ok: true });
  }
  return fail(404, 'Not found.');
}

/** A friendship is kept once, with the smaller id first. */
const pair = (x, y) => (x < y ? [x, y] : [y, x]);

/** What your friends see of you: your name and weeks, replaced whole like a group's. */
async function putPerson(request, env, id, tokenHash) {
  const body = await request.json().catch(() => null);
  const name = cleanName(body?.name, MAX_NAME);
  if (!name) throw new BadRequest('A name is needed.');
  const weeks = cleanWeeks(body?.weeks);
  const existing = await env.DB.prepare('SELECT token_hash FROM people WHERE id = ?').bind(id).first();
  if (existing && existing.token_hash !== tokenHash) return fail(403, 'That person belongs to someone else.');
  await env.DB
    .prepare(`INSERT INTO people (id, token_hash, name, weeks, updated_at) VALUES (?, ?, ?, ?, ?)
              ON CONFLICT (id) DO UPDATE SET name = excluded.name, weeks = excluded.weeks, updated_at = excluded.updated_at`)
    .bind(id, tokenHash, name, JSON.stringify(weeks), new Date().toISOString())
    .run();
  return json({ ok: true });
}

async function putPersonLive(request, env, id) {
  const live = await readLive(request);
  await env.DB.prepare('UPDATE people SET live = ?, live_since = ?, live_seen = ? WHERE id = ?')
    .bind(...live, id).run();
  return json({ ok: true });
}

/** Your friends' weeks and timers, and the groups you've been invited to. */
async function getFriends(env, id) {
  const [friends, invites] = await env.DB.batch([
    env.DB.prepare(`SELECT p.id, p.name, p.weeks, p.live, p.live_since, p.live_seen FROM friendships f
                    JOIN people p ON p.id = CASE WHEN f.a = ? THEN f.b ELSE f.a END
                    WHERE f.a = ? OR f.b = ?`).bind(id, id, id),
    env.DB.prepare(`SELECT i.group_code, g.name AS group_name, p.name AS from_name FROM invites i
                    JOIN groups g ON g.code = i.group_code LEFT JOIN people p ON p.id = i.from_person
                    WHERE i.person = ? ORDER BY i.created_at`).bind(id),
  ]);
  const now = Date.now();
  return json({
    friends: friends.results.map((p) => personOf(p, now)),
    invites: invites.results.map((i) => ({ code: i.group_code, name: i.group_name ?? null, from: i.from_name ?? null })),
  });
}

const personOf = (p, now) => ({ id: p.id, name: p.name, weeks: JSON.parse(p.weeks), live: liveOf(p, now) });

/** One friend code per person at a time: a new one replaces the last. */
async function makeFriendCode(env, id) {
  for (let attempt = 0; attempt < 5; attempt++) {
    const code = randomCode();
    const results = await env.DB.batch([
      env.DB.prepare('DELETE FROM friend_codes WHERE person = ? OR created_at < ?')
        .bind(id, new Date(Date.now() - FRIEND_CODE_MS).toISOString()),
      env.DB.prepare('INSERT OR IGNORE INTO friend_codes (code, person, created_at) VALUES (?, ?, ?)')
        .bind(code, id, new Date().toISOString()),
    ]);
    if (results[1].meta.changes === 1) return json({ code }, 201);
  }
  return fail(500, 'Could not make a friend code. Try again.');
}

/** Entering someone's friend code makes you friends. The code works once. */
async function addFriend(request, env, id) {
  const body = await request.json().catch(() => null);
  const code = normaliseCode(body?.code);
  if (!code) throw new BadRequest('A friend code is six letters and numbers, like ABC-DEF.');
  const found = await env.DB.prepare('SELECT person, created_at FROM friend_codes WHERE code = ?').bind(code).first();
  if (!found || Date.now() - Date.parse(found.created_at) > FRIEND_CODE_MS) return fail(404, 'No one has that friend code.');
  if (found.person === id) throw new BadRequest('That is your own friend code. Send it to a friend.');
  const friend = await env.DB.prepare('SELECT id, name, weeks, live, live_since, live_seen FROM people WHERE id = ?')
    .bind(found.person).first();
  if (!friend) return fail(404, 'No one has that friend code.');
  if (await friendCount(env, id) >= MAX_FRIENDS) return fail(409, 'You have too many friends.');
  const [a, b] = pair(id, found.person);
  await env.DB.batch([
    env.DB.prepare('INSERT OR IGNORE INTO friendships (a, b, created_at) VALUES (?, ?, ?)')
      .bind(a, b, new Date().toISOString()),
    env.DB.prepare('DELETE FROM friend_codes WHERE code = ?').bind(code),
  ]);
  return json({ friend: personOf(friend, Date.now()) });
}

async function friendCount(env, id) {
  const { count } = await env.DB.prepare('SELECT COUNT(*) AS count FROM friendships WHERE a = ? OR b = ?')
    .bind(id, id).first();
  return count;
}

/**
 * Befriends everyone who shares a group with you and has a person id. Each app does this
 * once, after 2.9.0 moves its groups over, so people who share a group end up friends
 * whichever of them updates first.
 */
async function connectGroupmates(env, id) {
  const { meta } = await env.DB
    .prepare(`INSERT OR IGNORE INTO friendships (a, b, created_at)
              SELECT DISTINCT MIN(o.person, ?), MAX(o.person, ?), ?
              FROM members mine JOIN members o ON o.group_code = mine.group_code
              JOIN people p ON p.id = o.person
              WHERE mine.person = ? AND o.person IS NOT NULL AND o.person != ?`)
    .bind(id, id, new Date().toISOString(), id, id)
    .run();
  return json({ added: meta.changes });
}

/** Asks a friend into a group you're in. Their app shows it until they join or decline. */
async function invite(request, env, id) {
  const body = await request.json().catch(() => null);
  const code = normaliseCode(body?.group);
  const to = isID(body?.to) ? body.to.toUpperCase() : null;
  if (!code || !to) throw new BadRequest('Bad invite.');
  const [a, b] = pair(id, to);
  const [inGroup, friends, already] = await env.DB.batch([
    env.DB.prepare('SELECT 1 FROM members WHERE group_code = ? AND person = ?').bind(code, id),
    env.DB.prepare('SELECT 1 FROM friendships WHERE a = ? AND b = ?').bind(a, b),
    env.DB.prepare('SELECT 1 FROM members WHERE group_code = ? AND person = ?').bind(code, to),
  ]);
  if (!inGroup.results.length) return fail(403, 'Only people in the group can invite to it.');
  if (!friends.results.length) return fail(403, 'You can only invite your friends.');
  if (!already.results.length) {
    await env.DB.prepare('INSERT OR IGNORE INTO invites (person, group_code, from_person, created_at) VALUES (?, ?, ?, ?)')
      .bind(to, code, id, new Date().toISOString()).run();
  }
  return json({ ok: true });
}

function randomCode() {
  const bytes = crypto.getRandomValues(new Uint8Array(CODE_LENGTH));
  return [...bytes].map((b) => ALPHABET[b % ALPHABET.length]).join('');
}

/**
 * A running timer from the request body, as the [live, live_since, live_seen] columns:
 * all null when it stopped.
 */
async function readLive(request) {
  const body = await request.json().catch(() => null);
  const live = body?.live;
  if (live == null) return [null, null, null];
  const seconds = live.seconds;
  if (!Number.isInteger(seconds) || seconds < 0 || seconds > 7 * 24 * 3600 || !Number.isInteger(live.colorSlot)) {
    throw new BadRequest('Bad timer.');
  }
  const now = Date.now();
  const name = live.name == null ? null : cleanName(live.name, MAX_SLICE_NAME);
  return [JSON.stringify({ name, colorSlot: live.colorSlot }), new Date(now - seconds * 1000).toISOString(),
    new Date(now).toISOString()];
}

/** "abc-def", "ABC DEF" and "abcdef" all name the same group. */
function normaliseCode(raw) {
  const code = decodeURIComponent(raw ?? '').toUpperCase().replace(/[^A-Z0-9]/g, '');
  return code.length === CODE_LENGTH && [...code].every((c) => ALPHABET.includes(c)) ? code : null;
}

async function createGroup(request, env) {
  const body = await request.json().catch(() => null);
  const name = cleanName(body?.name, MAX_GROUP_NAME);
  // A collision is about one in a billion, but retrying costs nothing.
  for (let attempt = 0; attempt < 5; attempt++) {
    const code = randomCode();
    const { meta } = await env.DB
      .prepare('INSERT OR IGNORE INTO groups (code, name, created_at) VALUES (?, ?, ?)')
      .bind(code, name, new Date().toISOString())
      .run();
    if (meta.changes === 1) return json({ code }, 201);
  }
  return fail(500, 'Could not make a group code. Try again.');
}

async function getGroup(env, code) {
  const group = await env.DB.prepare('SELECT code, name FROM groups WHERE code = ?').bind(code).first();
  if (!group) return fail(404, 'No group has that code.');
  const { results } = await env.DB
    .prepare('SELECT id, person, name, weeks, updated_at, live, live_since, live_seen FROM members WHERE group_code = ?')
    .bind(code)
    .all();
  const now = Date.now();
  return json({
    code,
    name: group.name ?? null,
    members: results.map((m) => ({
      id: m.id, person: m.person ?? null, name: m.name, weeks: JSON.parse(m.weeks), updatedAt: m.updated_at,
      live: liveOf(m, now),
    })),
  });
}

/**
 * A member's running timer, with how long it's been going by the server's clock, so
 * nobody's clock has to agree with anybody else's.
 */
function liveOf(m, now) {
  if (!m.live || !m.live_since || !m.live_seen) return null;
  if (now - Date.parse(m.live_seen) > LIVE_TIMEOUT_MS) return null;
  const { name, colorSlot } = JSON.parse(m.live);
  return { name, colorSlot, seconds: Math.max(0, Math.floor((now - Date.parse(m.live_since)) / 1000)) };
}

/** Anyone in the group can name it, or clear the name with an empty one. */
async function renameGroup(request, env, code) {
  const tokenHash = await hashToken(request);
  if (!tokenHash) return fail(401, 'Missing token.');
  const group = await env.DB.prepare('SELECT code FROM groups WHERE code = ?').bind(code).first();
  if (!group) return fail(404, 'No group has that code.');
  const member = await env.DB
    .prepare('SELECT id FROM members WHERE group_code = ? AND token_hash = ?')
    .bind(code, tokenHash)
    .first();
  if (!member) return fail(403, 'Only people in the group can rename it.');

  const body = await request.json().catch(() => null);
  if (typeof body?.name !== 'string') throw new BadRequest('A name is needed.');
  const name = cleanName(body.name, MAX_GROUP_NAME);
  await env.DB.prepare('UPDATE groups SET name = ? WHERE code = ?').bind(name, code).run();
  return json({ name });
}

async function putMember(request, env, code, id) {
  const tokenHash = await hashToken(request);
  if (!tokenHash) return fail(401, 'Missing token.');

  const group = await env.DB.prepare('SELECT code FROM groups WHERE code = ?').bind(code).first();
  if (!group) return fail(404, 'No group has that code.');

  const body = await request.json().catch(() => null);
  const name = cleanName(body?.name, MAX_NAME);
  if (!name) throw new BadRequest('A name is needed.');
  const weeks = cleanWeeks(body?.weeks);
  const person = await verifiedPerson(env, body);

  const existing = await env.DB
    .prepare('SELECT token_hash FROM members WHERE group_code = ? AND id = ?')
    .bind(code, id)
    .first();
  if (existing && existing.token_hash !== tokenHash) return fail(403, 'That member belongs to someone else.');
  if (!existing) {
    const { count } = await env.DB
      .prepare('SELECT COUNT(*) AS count FROM members WHERE group_code = ?')
      .bind(code)
      .first();
    if (count >= MAX_MEMBERS) return fail(409, 'This group is full.');
  }

  await env.DB.batch([
    env.DB
      .prepare(`INSERT INTO members (group_code, id, token_hash, name, weeks, updated_at, person)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (group_code, id) DO UPDATE
                SET name = excluded.name, weeks = excluded.weeks, updated_at = excluded.updated_at,
                    person = excluded.person`)
      .bind(code, id, tokenHash, name, JSON.stringify(weeks), new Date().toISOString(), person),
    // Once you're in, an invite to the group has done its job.
    env.DB.prepare('DELETE FROM invites WHERE person = ? AND group_code = ?').bind(person ?? '', code),
  ]);
  return json({ ok: true });
}

/**
 * The person id a member row claims, if it comes with that person's token. Apps from
 * before 2.9.0 send none, and nobody can claim to be someone else.
 */
async function verifiedPerson(env, body) {
  if (!isID(body?.person) || typeof body.personToken !== 'string') return null;
  const id = body.person.toUpperCase();
  const row = await env.DB.prepare('SELECT token_hash FROM people WHERE id = ?').bind(id).first();
  return row && row.token_hash === await sha256(body.personToken) ? id : null;
}

/** Starts, keeps alive, or stops a member's running timer. */
async function putLive(request, env, code, id) {
  const tokenHash = await hashToken(request);
  if (!tokenHash) return fail(401, 'Missing token.');
  const member = await env.DB
    .prepare('SELECT token_hash FROM members WHERE group_code = ? AND id = ?')
    .bind(code, id)
    .first();
  if (!member) return fail(404, 'Not in that group.');
  if (member.token_hash !== tokenHash) return fail(403, 'That member belongs to someone else.');

  const live = await readLive(request);
  await env.DB.prepare('UPDATE members SET live = ?, live_since = ?, live_seen = ? WHERE group_code = ? AND id = ?')
    .bind(...live, code, id).run();
  return json({ ok: true });
}

async function deleteMember(request, env, code, id) {
  const tokenHash = await hashToken(request);
  if (!tokenHash) return fail(401, 'Missing token.');
  await env.DB
    .prepare('DELETE FROM members WHERE group_code = ? AND id = ? AND token_hash = ?')
    .bind(code, id, tokenHash)
    .run();
  return json({ ok: true });
}

/**
 * Each app makes up its own id and secret token the first time it joins. Only a hash
 * of the token is kept, and only the app holding the token can change that member.
 */
async function hashToken(request) {
  const token = /^Bearer (.{16,200})$/.exec(request.headers.get('Authorization') ?? '')?.[1];
  return token ? sha256(token) : null;
}

async function sha256(token) {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(token));
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

class BadRequest extends Error {}

function cleanName(raw, max) {
  if (typeof raw !== 'string') return null;
  const name = raw.replace(/\s+/g, ' ').trim().slice(0, max);
  return name || null;
}

const isMinutes = (n) => Number.isInteger(n) && n >= 0 && n <= 7 * 24 * 60;

/** Week keys are each person's own Monday, as a calendar date. */
function cleanWeeks(raw) {
  if (!Array.isArray(raw) || raw.length > MAX_WEEKS) throw new BadRequest('Bad weeks.');
  return raw.map((w) => {
    if (!/^\d{4}-\d{2}-\d{2}$/.test(w?.week ?? '') || !isMinutes(w.total)) throw new BadRequest('Bad week.');
    if (!Array.isArray(w.slices) || w.slices.length > MAX_SLICES) throw new BadRequest('Bad slices.');
    return {
      week: w.week,
      total: w.total,
      // A null name is someone keeping their activities to themselves.
      slices: w.slices.map((s) => {
        if (!isMinutes(s?.minutes) || !Number.isInteger(s.colorSlot)) throw new BadRequest('Bad slice.');
        return { name: s.name == null ? null : cleanName(s.name, MAX_SLICE_NAME), minutes: s.minutes, colorSlot: s.colorSlot };
      }),
    };
  });
}
