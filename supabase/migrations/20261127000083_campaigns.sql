-- ============================================================
-- 83. Writing to the mailing list.
--
-- The list (73) could be kept here but not written to: a campaign was
-- composed in Mailchimp, from a copy of the list that was already out
-- of date. This lets the farm write to its own list from its own
-- mailbox.
--
-- A campaign is a subject and a few plain parts — a heading, a line
-- under it, a photograph, the message, a button — typed in Sales. The
-- database turns them into the email, the way it writes an order
-- confirmation (76): nobody pastes HTML, and every campaign looks like
-- the one before it. The message is typed as paragraphs with four
-- conveniences and no more:
--
--   **bold**                 bold
--   ## A heading             a heading within the message
--   [words](https://…)       a link; a bare https:// address is one too
--   [button]                 a line of its own: the button goes here
--                            (left out, it goes at the end)
--
-- Sending is the queue that already exists. campaign_send() writes one
-- row in `mail` for each address that is subscribed AT THAT MOMENT,
-- each with its own unsubscribe link, and marks the campaign sent. The
-- send-mail function carries them ten at a time, after anything else
-- that is waiting: an order confirmation never queues behind three
-- hundred of these. A campaign is sent once — pressing twice sends
-- nothing twice — and once sent its words cannot be changed.
--
-- Leaving the list. Every campaign email ends with a link that belongs
-- to that one subscriber (subscriber.token: a random key, with nothing
-- of theirs in it). It opens a page on the website, which asks once and
-- calls unsubscribe() — the only thing here a stranger may call. The
-- same link is given to the mail program (List-Unsubscribe), which is
-- what puts "Unsubscribe" beside the sender's name. The page asks
-- first because mail scanners follow every link in a message: a link
-- that unsubscribed on arrival would empty the list.
--
-- What it does not do: count opens or clicks, or notice a bounce. A
-- bounce comes back to the mailbox as a message; mark that address
-- bounced in the list by hand.
--
-- mail_claim() is replaced whole (as 76, with the order of sending).
--
-- Safe to run more than once.
-- ============================================================

-- ------------------------------------------------------------
-- The key a subscriber's unsubscribe link carries
-- ------------------------------------------------------------

alter table subscriber
  add column if not exists token uuid not null default gen_random_uuid();
create unique index if not exists subscriber_token_uq on subscriber (token);

comment on column subscriber.token is
  'What this person''s unsubscribe link carries. Random; says nothing about them.';

-- The logo at the top of an email to the list. An email cannot use a
-- file from these pages: it needs a web address anyone can load.
alter table farm_business
  add column if not exists mail_logo_url text;

comment on column farm_business.mail_logo_url is
  'The logo at the top of an email to the mailing list: an https address. Empty, the farm''s name is written instead.';

-- ------------------------------------------------------------
-- A campaign
-- ------------------------------------------------------------

create table if not exists campaign (
  id           uuid primary key default gen_random_uuid(),
  farm_id      uuid not null default current_farm() references farm(id),
  subject      text not null,
  preview      text,                 -- the line an inbox shows beside the subject
  heading      text,
  lead         text,                 -- one line under the heading
  photo_url    text,
  body         text not null default '',
  button_label text,
  button_url   text,
  status       text not null default 'draft' check (status in ('draft', 'sent')),
  sent_at      timestamptz,
  sent_by      uuid references farm_user(id),
  recipients   int,                  -- how many it was queued for
  recorded_by  uuid references farm_user(id) default auth.uid(),
  created_at   timestamptz not null default now(),
  constraint campaign_subject_ck check (btrim(subject) <> ''),
  constraint campaign_photo_ck   check (photo_url  is null or photo_url  ~ '^https://[^\s<>"]+$'),
  constraint campaign_button_ck  check (button_url is null or button_url ~ '^(https://|mailto:)[^\s<>"]+$')
);
create index if not exists campaign_farm_idx on campaign (farm_id, created_at desc);

comment on table campaign is
  'An email to the mailing list: its parts as typed. Sent once by campaign_send(), which queues one row in mail per subscriber.';

drop trigger if exists campaign_changed on campaign;
create trigger campaign_changed after update or delete on campaign
  for each row execute function log_record_change();

alter table campaign enable row level security;

-- A draft is the farm's to write. Once sent it is a record: nobody
-- changes or deletes it, and only campaign_send() makes it so.
drop policy if exists campaign_read   on campaign;
drop policy if exists campaign_insert on campaign;
drop policy if exists campaign_update on campaign;
drop policy if exists campaign_delete on campaign;
create policy campaign_read on campaign
  for select to authenticated using (farm_id = (select current_farm()) and (select can_read()));
create policy campaign_insert on campaign
  for insert to authenticated
  with check (farm_id = (select current_farm()) and (select can_write()) and status = 'draft');
create policy campaign_update on campaign
  for update to authenticated
  using      (farm_id = (select current_farm()) and (select can_write()) and status = 'draft')
  with check (farm_id = (select current_farm()) and (select can_write()) and status = 'draft');
create policy campaign_delete on campaign
  for delete to authenticated
  using (farm_id = (select current_farm()) and (select can_write()) and status = 'draft');

-- Only the words can be written from a page; never who sent it or when.
revoke all on campaign from anon, authenticated;
grant select, delete on campaign to authenticated;
grant insert (subject, preview, heading, lead, photo_url, body, button_label, button_url),
      update (subject, preview, heading, lead, photo_url, body, button_label, button_url)
   on campaign to authenticated;

-- ------------------------------------------------------------
-- The queue learns what a campaign email is
-- ------------------------------------------------------------

alter table mail
  add column if not exists campaign_id     uuid references campaign(id)   on delete set null,
  add column if not exists subscriber_id   uuid references subscriber(id) on delete set null,
  add column if not exists unsubscribe_url text;

alter table mail drop constraint if exists mail_kind_check;
alter table mail add  constraint mail_kind_check
  check (kind in ('order', 'order_notice', 'invoice', 'test', 'campaign'));

create index if not exists mail_campaign_idx on mail (campaign_id, status) where campaign_id is not null;

comment on column mail.unsubscribe_url is
  'For an email to the list: this recipient''s own unsubscribe link, which the sender also gives to the mail program.';

-- ------------------------------------------------------------
-- How a message is written out
-- ------------------------------------------------------------

-- One paragraph as typed -> HTML. Escaped first, so nothing typed is
-- ever markup; then links, then bold, then the line breaks.
create or replace function rich_line(p text) returns text
language sql immutable set search_path = public as $$
  select replace(
           regexp_replace(
             regexp_replace(
               regexp_replace(html_esc(p),
                 '\[([^\]\n]+)\]\((https://[^\s()<>]+)\)',
                 '<a href="\2" style="color:#1d5c33">\1</a>', 'g'),
               '(^|[\s(])(https://[^\s<>]*[^\s<>.,;:!?)])',
               '\1<a href="\2" style="color:#1d5c33">\2</a>', 'g'),
             '\*\*([^*\n]+)\*\*', '<b>\1</b>', 'g'),
           E'\n', '<br>')
$$;

-- The same paragraph for the plain-text copy of the email.
create or replace function plain_line(p text) returns text
language sql immutable set search_path = public as $$
  select replace(
           regexp_replace(
             regexp_replace(p, '\[([^\]\n]+)\]\((https://[^\s()<>]+)\)', '\1: \2', 'g'),
             '^##\s+', ''),
           '**', '')
$$;

-- Typed text as paragraphs: a blank line starts one, "## " makes it a heading.
create or replace function campaign_part_html(p text) returns text
language sql immutable set search_path = public as $$
  select coalesce(string_agg(
           case when s.x ~ '^##\s+'
                then '<p style="margin:24px 0 10px;font-family:Georgia,''Times New Roman'',serif;font-size:20px;line-height:1.3;font-weight:bold;color:#16211b">'
                     || html_esc(regexp_replace(s.x, '^##\s+', '')) || '</p>'
                else '<p style="margin:0 0 16px">' || rich_line(s.x) || '</p>' end,
           '' order by s.n), '')
    from (select btrim(t.x, E' \n\t') as x, t.n
            from regexp_split_to_table(coalesce(p, ''), E'\n[ \t]*\n+') with ordinality as t(x, n)) s
   where s.x <> ''
$$;

create or replace function campaign_part_text(p text) returns text
language sql immutable set search_path = public as $$
  select coalesce(string_agg(plain_line(s.x), E'\n\n' order by s.n), '')
    from (select btrim(t.x, E' \n\t') as x, t.n
            from regexp_split_to_table(coalesce(p, ''), E'\n[ \t]*\n+') with ordinality as t(x, n)) s
   where s.x <> ''
$$;

-- Where a farm's unsubscribe page is: on its website.
create or replace function campaign_unsub_base(p_farm uuid) returns text
language sql stable security definer set search_path = public as $$
  select 'https://' || nullif(btrim(regexp_replace(lower(b.website), '^https?://', ''), ' /'), '') || '/unsubscribe'
    from farm_business b where b.farm_id = p_farm
$$;

-- A campaign's parts -> the email, as text (t) and as HTML (h).
-- p is the campaign as a row or as it stands in the editor. Where the
-- reader's own unsubscribe link goes, both say %%UNSUBSCRIBE%%.
create or replace function campaign_write(p_farm uuid, p jsonb, out t text, out h text)
language plpgsql stable security definer set search_path = public as $$
declare
  ph      constant text := '%%UNSUBSCRIBE%%';
  sans    constant text := '-apple-system,''Segoe UI'',Helvetica,Arial,sans-serif';
  serif   constant text := 'Georgia,''Times New Roman'',serif';
  f       farm%rowtype;
  b       farm_business%rowtype;
  v_prev  text := nullif(btrim(p ->> 'preview'), '');
  v_head  text := nullif(btrim(p ->> 'heading'), '');
  v_lead  text := nullif(btrim(p ->> 'lead'), '');
  v_photo text := nullif(btrim(p ->> 'photo_url'), '');
  v_body  text := replace(coalesce(p ->> 'body', ''), E'\r', '');
  v_label text := nullif(btrim(p ->> 'button_label'), '');
  v_url   text := nullif(btrim(p ->> 'button_url'), '');
  v_site  text;
  v_logo  text;
  parts   text[];
  rest    text;
  btn_h   text := '';
  btn_t   text := '';
begin
  select * into f from farm where id = p_farm;
  select * into b from farm_business where farm_id = p_farm;
  v_site := 'https://' || nullif(btrim(regexp_replace(lower(b.website), '^https?://', ''), ' /'), '');
  v_logo := case when b.mail_logo_url ~ '^https://[^\s<>"]+$' then b.mail_logo_url end;

  -- Anything that is not a plain https address is not used at all.
  if v_photo !~ '^https://[^\s<>"]+$' then v_photo := null; end if;
  if v_url !~ '^(https://|mailto:)[^\s<>"]+$' then v_url := null; end if;

  if v_label is not null and v_url is not null then
    btn_h := '<table role="presentation" align="center" cellpadding="0" cellspacing="0" style="margin:10px auto 26px"><tr>'
          || '<td align="center" bgcolor="#1d5c33" style="background:#1d5c33;border-radius:4px">'
          || '<a href="' || html_esc(v_url) || '" style="display:inline-block;padding:15px 34px;font-family:' || sans
          || ';font-size:17px;font-weight:bold;color:#ffffff;text-decoration:none">' || html_esc(v_label) || '</a>'
          || '</td></tr></table>';
    btn_t := v_label || ': ' || v_url;
  end if;

  -- The button goes where a line says [button]; otherwise after the message.
  parts := regexp_split_to_array(v_body, '(^|\n)[ \t]*\[button\][ \t]*(\n|$)', 'i');
  rest  := array_to_string(parts[2:], E'\n\n');

  t := concat_ws(E'\n\n',
         v_head, v_lead,
         nullif(campaign_part_text(parts[1]), ''),
         nullif(btn_t, ''),
         nullif(campaign_part_text(rest), ''),
         '--' || E'\n' || concat_ws(E'\n', f.name,
                    nullif(concat_ws(' · ', nullif(b.email, ''), nullif(b.website, '')), '')),
         'You are receiving this because you are on the ' || f.name || ' mailing list.' || E'\n'
           || 'To stop: ' || ph);

  h := coalesce('<div style="display:none;max-height:0;overflow:hidden;mso-hide:all;font-size:1px;line-height:1px;color:#ffffff">'
                || html_esc(v_prev) || '</div>', '')
    || '<table role="presentation" align="center" width="600" cellpadding="0" cellspacing="0" '
    || 'style="width:100%;max-width:600px;margin:0 auto;border-collapse:collapse;border:1px solid #dfe4dc;background:#ffffff">'

    -- who it is from
    || '<tr><td align="center" style="padding:26px 24px 14px;font-family:' || serif || ';font-size:22px;font-weight:bold;color:#16211b">'
    || coalesce('<a href="' || html_esc(v_site) || '/" style="text-decoration:none;color:#16211b">', '')
    || coalesce('<img src="' || html_esc(v_logo) || '" width="132" alt="' || html_esc(f.name)
                || '" style="display:block;border:0;width:132px;height:auto;margin:0 auto">', html_esc(f.name))
    || case when v_site is not null then '</a>' else '' end
    || '</td></tr>'

    -- the heading and the line under it
    || case when v_head is null and v_lead is null then '' else
         '<tr><td align="center" style="padding:8px 28px 22px;font-family:' || serif || ';color:#16211b">'
         || coalesce('<h1 style="margin:0 0 10px;font-size:34px;line-height:1.15;font-weight:bold;color:#16211b">' || html_esc(v_head) || '</h1>', '')
         || coalesce('<p style="margin:0;font-size:19px;line-height:1.4;color:#16211b">' || html_esc(v_lead) || '</p>', '')
         || '</td></tr>' end

    -- the photograph, which goes where the button goes
    || coalesce('<tr><td style="padding:0">'
         || coalesce('<a href="' || html_esc(coalesce(v_url, v_site || '/')) || '">', '')
         || '<img src="' || html_esc(v_photo) || '" width="600" alt="' || coalesce(html_esc(v_head), '')
         || '" style="display:block;border:0;width:100%;max-width:600px;height:auto">'
         || case when coalesce(v_url, v_site) is not null then '</a>' else '' end
         || '</td></tr>', '')

    -- the message
    -- (a long web address must wrap, or it pushes the whole email wider than a phone)
    || '<tr><td style="padding:28px 28px 12px;font-family:' || sans || ';font-size:16px;line-height:1.6;color:#2b352f;overflow-wrap:anywhere;word-break:break-word">'
    || campaign_part_html(parts[1]) || btn_h || campaign_part_html(rest)
    || '</td></tr>'

    -- who sent it, why you have it, and how to stop it
    || '<tr><td align="center" style="padding:20px 28px 24px;background:#16211b;font-family:' || sans
    || ';font-size:12px;line-height:1.6;color:#aab7af;overflow-wrap:anywhere;word-break:break-word">'
    || '<p style="margin:0 0 8px;color:#ffffff"><b>' || html_esc(f.name) || '</b>'
    || coalesce(' &nbsp;&middot;&nbsp; <a href="' || html_esc(v_site) || '/" style="color:#ffffff;text-decoration:none">'
                || html_esc(regexp_replace(v_site, '^https://', '')) || '</a>', '')
    || coalesce(' &nbsp;&middot;&nbsp; <a href="mailto:' || html_esc(nullif(b.email, '')) || '" style="color:#ffffff;text-decoration:none">'
                || html_esc(b.email) || '</a>', '')
    || '</p>'
    || '<p style="margin:0 0 8px">You are receiving this because you are on the ' || html_esc(f.name) || ' mailing list.</p>'
    || '<p style="margin:0"><a href="' || ph || '" style="color:#aab7af">Unsubscribe</a></p>'
    || '</td></tr></table>';
end $$;

-- ------------------------------------------------------------
-- What Sales asks
-- ------------------------------------------------------------

-- The email as it would arrive, for the editor to show. p is what is
-- typed there, saved or not.
create or replace function campaign_preview(p jsonb) returns text
language plpgsql stable security definer set search_path = public as $$
declare
  fid uuid := current_farm();
  r   record;
begin
  if fid is null or not can_read() then
    raise exception 'Only someone on this farm can see its email';
  end if;
  select * into r from campaign_write(fid, p);
  return '<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><base target="_blank"></head>'
      || '<body style="margin:0;padding:16px;background:#ffffff">'
      || replace(r.h, '%%UNSUBSCRIBE%%', '#') || '</body></html>';
end $$;

-- One copy, to the farm's own address or one typed in. Its unsubscribe
-- link opens the page and unsubscribes nobody.
create or replace function campaign_test(p_campaign uuid, p_to text default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  fid    uuid := current_farm();
  c      campaign;
  r      record;
  v_base text;
  v_link text;
  mid    uuid;
begin
  if fid is null or not can_write() then
    raise exception 'Only someone who records for this farm can send its email';
  end if;
  select * into c from campaign where id = p_campaign and farm_id = fid;
  if not found then
    raise exception 'No such campaign on this farm';
  end if;
  v_base := campaign_unsub_base(fid);
  if v_base is null then
    raise exception 'Add the website in Sales → Settings first: the unsubscribe link in every email opens a page there';
  end if;
  v_link := v_base || '?t=test';
  select * into r from campaign_write(fid, to_jsonb(c));
  mid := mail_put(fid, 'test', null, null,
                  coalesce(nullif(btrim(p_to), ''), (select b.email from farm_business b where b.farm_id = fid)),
                  null, null, c.subject,
                  replace(r.t, '%%UNSUBSCRIBE%%', v_link), replace(r.h, '%%UNSUBSCRIBE%%', html_esc(v_link)));
  update mail set unsubscribe_url = v_link where id = mid;
  return mid;
end $$;

-- To the list. One row in the queue for everyone subscribed now; an
-- address mail could not go to is left out and counted.
create or replace function campaign_send(p_campaign uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  ok     constant text := '^[^@\s<>,;:"()\[\]\\]+@[a-z0-9.-]+\.[a-z]{2,}$';
  fid    uuid := current_farm();
  c      campaign;
  r      record;
  v_from text;
  v_name text;
  v_base text;
  n_all  int;
  n      int;
begin
  if fid is null or not can_write() then
    raise exception 'Only someone who records for this farm can send its email';
  end if;
  -- Locked, so two presses are one send: the second waits, then finds it sent.
  select * into c from campaign where id = p_campaign and farm_id = fid for update;
  if not found then
    raise exception 'No such campaign on this farm';
  end if;
  if c.status <> 'draft' then
    raise exception 'This was already sent, on %', to_char(c.sent_at at time zone 'Australia/Melbourne', 'FMDD FMMonth YYYY at HH24:MI');
  end if;

  select nullif(lower(btrim(b.email)), ''), f.name into v_from, v_name
    from farm f left join farm_business b on b.farm_id = f.id
   where f.id = fid;
  if v_from is null then
    raise exception 'Add the farm''s email address in Sales → Settings first';
  end if;
  v_base := campaign_unsub_base(fid);
  if v_base is null then
    raise exception 'Add the website in Sales → Settings first: the unsubscribe link in every email opens a page there';
  end if;

  select * into r from campaign_write(fid, to_jsonb(c));
  select count(*) into n_all from subscriber s where s.farm_id = fid and s.status = 'subscribed';

  insert into mail (farm_id, kind, campaign_id, subscriber_id, from_email, from_name,
                    to_email, to_name, subject, body_text, body_html, unsubscribe_url)
  select fid, 'campaign', c.id, s.id, v_from, v_name,
         lower(btrim(s.email)),
         nullif(btrim(regexp_replace(concat_ws(' ', s.first_name, s.last_name), '[\r\n\t]+', ' ', 'g')), ''),
         left(btrim(regexp_replace(c.subject, '[\r\n\t]+', ' ', 'g')), 200),
         replace(r.t, '%%UNSUBSCRIBE%%', u.link),
         replace(r.h, '%%UNSUBSCRIBE%%', html_esc(u.link)),
         u.link
    from subscriber s
   cross join lateral (select v_base || '?t=' || s.token || '&c=' || c.id as link) u
   where s.farm_id = fid and s.status = 'subscribed'
     and length(btrim(s.email)) <= 200 and lower(btrim(s.email)) ~ ok;
  get diagnostics n = row_count;
  if n = 0 then
    raise exception 'Nobody on the mailing list is subscribed';
  end if;

  update campaign set status = 'sent', sent_at = now(), sent_by = auth.uid(), recipients = n
   where id = c.id;
  return jsonb_build_object('queued', n, 'skipped', n_all - n);
end $$;

-- Try again the ones that did not go. Not the ones that may have: a
-- sender that stopped part-way leaves those for a person to look at.
create or replace function campaign_retry(p_campaign uuid) returns int
language plpgsql security definer set search_path = public as $$
declare
  n int;
begin
  if current_farm() is null or not can_write() then
    raise exception 'Only someone who records for this farm can send its email';
  end if;
  update mail m set status = 'queued', queued_at = now(), error = null
   where m.campaign_id = p_campaign and m.farm_id = current_farm() and m.status = 'failed'
     and coalesce(m.error, '') not like 'The sender stopped part-way%'
     -- and never to someone who has left the list since
     and exists (select 1 from subscriber s where s.id = m.subscriber_id and s.status = 'subscribed');
  get diagnostics n = row_count;
  return n;
end $$;

-- ------------------------------------------------------------
-- Leaving the list: the one thing a stranger may ask.
--
-- p_token is what the link carried. Someone already off the list stays
-- as they were — the date they left is not moved. Says nothing about
-- who the token belongs to.
-- ------------------------------------------------------------

create or replace function unsubscribe(p_token text, p_campaign text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  s     subscriber;
  v_tok uuid;
  v_cid uuid;
  v_sub text;
begin
  if lower(btrim(coalesce(p_token, ''))) = 'test' then
    return jsonb_build_object('ok', true, 'test', true);
  end if;
  begin
    v_tok := btrim(p_token)::uuid;
  exception when others then
    return jsonb_build_object('ok', false);
  end;
  begin
    v_cid := nullif(btrim(p_campaign), '')::uuid;
  exception when others then
    v_cid := null;
  end;

  select * into s from subscriber where token = v_tok;
  if not found then
    return jsonb_build_object('ok', false);
  end if;
  if s.status = 'subscribed' then
    select c.subject into v_sub from campaign c where c.id = v_cid and c.farm_id = s.farm_id;
    update subscriber
       set status = 'unsubscribed', status_on = now(),
           status_note = coalesce('Unsubscribed from “' || v_sub || '”', 'Unsubscribed by the link in an email')
     where id = s.id;
  end if;
  return jsonb_build_object('ok', true, 'farm', (select f.name from farm f where f.id = s.farm_id));
end $$;

-- ------------------------------------------------------------
-- The sender's question, with an order to it: everything else first,
-- the list last. (As 76 otherwise.)
-- ------------------------------------------------------------

create or replace function mail_claim(p_limit int default 10) returns setof mail
language plpgsql security definer set search_path = public as $$
begin
  update mail set status = 'failed',
                  error  = 'Not sent within a day of being asked for, so not sent at all'
   where status = 'queued' and queued_at < now() - interval '1 day';
  update mail set status = 'failed',
                  error  = 'The sender stopped part-way. This may or may not have gone: look in the Sent folder before sending it again.'
   where status = 'sending' and claimed_at < now() - interval '10 minutes';

  return query
    update mail m
       set status = 'sending', attempts = m.attempts + 1, claimed_at = now(), error = null
     where m.id in (select q.id from mail q
                     where q.status = 'queued'
                     order by (q.kind = 'campaign'), q.queued_at
                     limit greatest(least(coalesce(p_limit, 10), 50), 1)
                       for update skip locked)
    returning m.*;
end $$;

-- ------------------------------------------------------------
-- What the pages read
-- ------------------------------------------------------------

-- The email log, as 76, and which campaign a row belongs to.
create or replace view v_mail with (security_invoker = on) as
select m.id, m.farm_id, m.kind, m.order_id, m.invoice_id, m.to_email, m.to_name, m.subject,
       m.status, m.error, m.attempts, m.created_at, m.sent_at, m.body_text,
       order_ref(fb.order_prefix, o.order_no) as order_ref,
       i.invoice_no,
       m.campaign_id
  from mail m
  left join customer_order o on o.id = m.order_id
  left join invoice i        on i.id = m.invoice_id
  left join farm_business fb on fb.farm_id = m.farm_id;

revoke all on v_mail from anon, authenticated;
grant select on v_mail to authenticated;

-- A campaign, and how its sending is going.
create or replace view v_campaign with (security_invoker = on) as
select c.id, c.farm_id, c.subject, c.preview, c.heading, c.lead, c.photo_url, c.body,
       c.button_label, c.button_url, c.status, c.sent_at, c.recipients, c.created_at,
       coalesce(n.queued, 0)  as queued,
       coalesce(n.sending, 0) as sending,
       coalesce(n.sent, 0)    as sent,
       coalesce(n.failed, 0)  as failed
  from campaign c
  left join lateral (
    select count(*) filter (where m.status = 'queued')::int  as queued,
           count(*) filter (where m.status = 'sending')::int as sending,
           count(*) filter (where m.status = 'sent')::int    as sent,
           count(*) filter (where m.status = 'failed')::int  as failed
      from mail m where m.campaign_id = c.id) n on true;

revoke all on v_campaign from anon, authenticated;
grant select on v_campaign to authenticated;

-- ------------------------------------------------------------
-- Who may ask
-- ------------------------------------------------------------

revoke execute on function rich_line(text), plain_line(text), campaign_part_html(text), campaign_part_text(text),
                           campaign_unsub_base(uuid), campaign_write(uuid, jsonb), mail_claim(int)
  from public, anon, authenticated;
grant execute on function mail_claim(int) to service_role;

revoke execute on function campaign_preview(jsonb), campaign_test(uuid, text), campaign_send(uuid), campaign_retry(uuid)
  from public, anon;
grant execute on function campaign_preview(jsonb), campaign_test(uuid, text), campaign_send(uuid), campaign_retry(uuid)
  to authenticated;

revoke execute on function unsubscribe(text, text) from public;
grant  execute on function unsubscribe(text, text) to anon, authenticated;

notify pgrst, 'reload schema';
