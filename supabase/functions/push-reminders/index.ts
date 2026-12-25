// Sends "booking is open" push notifications. Called every minute by pg_cron
// with the x-cron-secret header; also answers GET ?key with the public VAPID key.
import postgres from 'npm:postgres@3.4.5';
import { generateVapid, sendPush, type Vapid } from './webpush.ts';

const sql = postgres(Deno.env.get('SUPABASE_DB_URL')!, { prepare: false, max: 1 });
const SUBJECT = 'mailto:hello@strongby.app';

async function keys() {
  let [k] = await sql`select vapid_public, vapid_private_jwk, cron_secret from private.push_keys where id = 1`;
  if (k && !k.vapid_public) {
    const g = await generateVapid();
    [k] = await sql`update private.push_keys set vapid_public = ${g.publicKey}, vapid_private_jwk = ${sql.json(g.privateJwk)}
                    where id = 1 and vapid_public is null returning vapid_public, vapid_private_jwk, cron_secret`;
    if (!k) [k] = await sql`select vapid_public, vapid_private_jwk, cron_secret from private.push_keys where id = 1`;
  }
  return k as { vapid_public: string; vapid_private_jwk: JsonWebKey; cron_secret: string } | undefined;
}

Deno.serve(async (req) => {
  const k = await keys();
  if (!k) return new Response('not configured', { status: 500 });
  if (req.method === 'GET') {
    return new Response(JSON.stringify({ publicKey: k.vapid_public }), {
      headers: { 'content-type': 'application/json', 'access-control-allow-origin': '*' },
    });
  }
  if (req.headers.get('x-cron-secret') !== k.cron_secret) return new Response('forbidden', { status: 403 });

  const v: Vapid = { publicKey: k.vapid_public, privateJwk: k.vapid_private_jwk, subject: SUBJECT };
  // Claim due reminders atomically so overlapping runs never double-send.
  const due = await sql`
    with d as (
      update public.push_reminders r set sent_at = now()
       where r.sent_at is null and r.notify_at <= now() and r.starts_at > now()
         and exists (select 1 from auth.users u join private.allowed_emails a on a.email = lower(u.email) where u.id = r.user_id)
      returning r.user_id, r.key, r.title, r.body, r.url, r.starts_at)
    select d.*, s.id as sid, s.endpoint, s.p256dh, s.auth
      from d join public.push_subscriptions s on s.user_id = d.user_id
     limit 500`;

  let sent = 0, gone = 0, failed = 0;
  for (const r of due) {
    try {
      const ttl = Math.floor((new Date(r.starts_at).getTime() - Date.now()) / 1000);
      const st = await sendPush({ endpoint: r.endpoint, p256dh: r.p256dh, auth: r.auth },
        { title: r.title, body: r.body, url: r.url, tag: r.key }, v, ttl);
      await sql`update public.push_reminders set push_status = left(coalesce(push_status || ' ', '') || ${new URL(r.endpoint).host + ':' + st + '@' + new Date().toISOString().slice(11, 19)}, 200)
                where user_id = ${r.user_id} and key = ${r.key}`;
      if (st === 404 || st === 410) { await sql`delete from public.push_subscriptions where id = ${r.sid}`; gone++; }
      else if (st >= 200 && st < 300) sent++;
      else { failed++; console.log('push failed', st, new URL(r.endpoint).host); }
    } catch (e) { failed++; console.log('push error', String(e)); }
  }
  return new Response(JSON.stringify({ due: due.length, sent, gone, failed }), { headers: { 'content-type': 'application/json' } });
});
