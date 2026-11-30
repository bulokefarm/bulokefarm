-- ============================================================
-- 88. When a delivery is expected, from the carrier's schedule.
--
-- delivery_zone has had the carrier's schedule since 70: every suburb
-- it goes to and the days of the week it is there. An order knew its
-- delivery day only if someone worked it out from that and typed it in
-- ("Deliver on"); until then the manifest fell back on the harvest's
-- first delivery day, which for most places is not a day the carrier
-- runs, and the customer was told "from" a date.
--
-- expected_delivery_on() is the working-out: the carrier's first run to
-- a suburb on or after the day the harvest's deliveries start. The
-- start is the harvest's delivery_on, or its interstate_on for a place
-- on the carrier's National schedule (delivery_on if there is none).
-- A suburb is looked up by name within its postcode, because five
-- postcodes have suburbs on different runs; a suburb the schedule does
-- not name gets the days of its postcode. A place that is not on the
-- schedule, or a harvest with no delivery day, has no expected day.
--
-- It does not move with the calendar: for an order written after the
-- deliveries began it is still the first run after they began, so it
-- can be a day already gone. "Deliver on" is for saying otherwise.
--
-- v_order gains expected_on, at the end: that day, for a delivery on a
-- harvest. It is the schedule's answer whether or not a day has been
-- typed on the order; what an order is going out on is deliver_on if
-- there is one, else expected_on. (to_street, to_suburb, to_state and
-- to_postcode are written once now, in a lateral, because the schedule
-- needs two of them; they are what they were.)
--
-- What reads it:
--   queue_order_mail()   the confirmation says "Delivery: expected
--                        Tuesday 8 December 2026" where it said "from"
--                        the harvest's dates. A day typed on the order
--                        is still said plainly; a place off the
--                        schedule still gets the "from" dates. 85's,
--                        replaced whole; nothing else in it changes.
--   place_order()        hands the website expected_on, so its thank-you
--                        page says what the email says (site/site.js,
--                        whenLine). 77's, replaced whole.
--   butcher_delivery()   each delivery carries expected_on, so the
--                        butcher's list and the manifest made there use
--                        it as Sales does (public/carrier.js). 79's,
--                        replaced whole.
--
-- Someone with no login still reads nothing: expected_delivery_on() is
-- not theirs to call, and reads only what its caller may read.
-- ============================================================

create or replace function expected_delivery_on(p_farm uuid, p_postcode text, p_suburb text,
                                                p_from date, p_interstate_from date) returns date
language sql stable set search_path = public as $$
  with place as (
    -- The carrier's rows for the place: the suburb's own where the
    -- schedule names it, else every row of the postcode.
    select z.mon, z.tue, z.wed, z.thu, z.fri, z.sat, z.region
      from delivery_zone z
     where z.farm_id = p_farm
       and z.postcode = btrim(coalesce(p_postcode, ''))
       and (lower(z.suburb) = lower(btrim(coalesce(p_suburb, '')))
            or not exists (select 1 from delivery_zone s
                            where s.farm_id = p_farm and s.postcode = z.postcode
                              and lower(s.suburb) = lower(btrim(coalesce(p_suburb, '')))))
  ), run as (
    -- Sunday first, as extract(dow) counts; the carrier has no Sunday.
    select array[false, bool_or(mon), bool_or(tue), bool_or(wed), bool_or(thu), bool_or(fri), bool_or(sat)] as days,
           case when bool_or(region = 'National') then coalesce(p_interstate_from, p_from) else p_from end as start
      from place
    having count(*) > 0
  )
  select r.start + n
    from run r, generate_series(0, 6) as n
   where r.days[extract(dow from r.start + n)::int + 1]
   order by n
   limit 1
$$;

comment on function expected_delivery_on(uuid, text, text, date, date) is
  'The carrier''s first run to a suburb on or after the day deliveries start (the interstate day for a place on the National schedule). Null for a place the schedule does not have (88).';

revoke execute on function expected_delivery_on(uuid, text, text, date, date) from public, anon;
grant  execute on function expected_delivery_on(uuid, text, text, date, date) to authenticated, service_role;

-- ------------------------------------------------------------
-- v_order: as 87, and the day the schedule says
-- ------------------------------------------------------------

create or replace view v_order with (security_invoker = on) as
select o.id, o.farm_id, o.order_no,
       order_ref(fb.order_prefix, o.order_no)                    as ref,
       o.customer_id, c.name as customer_name, c.company as customer_company,
       c.email as customer_email, c.phone as customer_phone,
       o.harvest_id, h.code as harvest_code, h.kind as harvest_kind,
       o.placed_on, o.source, o.status, o.fulfilment,
       coalesce(nullif(o.ship_name, ''),  case when d.theirs then nullif(c.delivery_name, '')  end, c.name)  as to_name,
       coalesce(nullif(o.ship_phone, ''), case when d.theirs then nullif(c.delivery_phone, '') end, c.phone) as to_phone,
       coalesce(nullif(o.ship_alt_phone, ''), c.alt_phone)       as to_alt_phone,
       a.street   as to_street,
       a.suburb   as to_suburb,
       a.state    as to_state,
       a.postcode as to_postcode,
       o.ship_name, o.ship_phone, o.ship_alt_phone, o.ship_street, o.ship_suburb,
       o.ship_state, o.ship_postcode, o.ship_type, o.ship_instructions,
       o.deliver_on, o.delivery_fee_cents, o.carrier, o.carrier_ref, o.carrier_no, o.tracking_url,
       o.customer_note, o.note, o.created_at,
       coalesce(t.items, '')                                     as items,
       coalesce(t.packs, 0)::int                                 as packs,
       coalesce(t.kg, 0)                                         as kg,
       t.actual_kg,
       coalesce(t.cartons, 0)::int                               as cartons,
       coalesce(t.goods_cents, 0)::int                           as goods_cents,
       (coalesce(t.gst_cents, 0) + round(o.delivery_fee_cents * 0.10))::int as gst_cents,
       (coalesce(t.goods_cents, 0) + o.delivery_fee_cents
          + coalesce(t.gst_cents, 0) + round(o.delivery_fee_cents * 0.10))::int as total_cents,
       coalesce(p.paid_cents, 0)::int                            as paid_cents,
       (coalesce(t.goods_cents, 0) + o.delivery_fee_cents
          + coalesce(t.gst_cents, 0) + round(o.delivery_fee_cents * 0.10)
          - coalesce(p.paid_cents, 0))::int                      as due_cents,
       least(coalesce(t.deposit_cents, 0), coalesce(t.goods_cents, 0))::int as deposit_cents,
       coalesce(t.unpacked, 0)::int                              as unpacked,
       i.invoices,
       -- (88) appended: the carrier's first run there once this harvest's deliveries start
       case when o.fulfilment = 'delivery' and o.harvest_id is not null
            then expected_delivery_on(o.farm_id, a.postcode, a.suburb, h.delivery_on, h.interstate_on) end as expected_on
  from customer_order o
  join customer c            on c.id = o.customer_id
  -- (87) A delivery with no address typed on it, for a customer who has a
  -- delivery address: that is where it goes.
  cross join lateral (select o.fulfilment = 'delivery' and coalesce(o.ship_street, '') = ''
                             and coalesce(c.delivery_street, '') <> '' as theirs) d
  -- (88) Where it is going, by that rule, written once: the carrier's schedule
  -- is looked up by two of these.
  cross join lateral (select
       case when coalesce(o.ship_street, '') <> '' then o.ship_street   when d.theirs then c.delivery_street   else c.street   end as street,
       case when coalesce(o.ship_street, '') <> '' then o.ship_suburb   when d.theirs then c.delivery_suburb   else c.suburb   end as suburb,
       case when coalesce(o.ship_street, '') <> '' then o.ship_state    when d.theirs then c.delivery_state    else c.state    end as state,
       case when coalesce(o.ship_street, '') <> '' then o.ship_postcode when d.theirs then c.delivery_postcode else c.postcode end as postcode) a
  left join harvest h        on h.id = o.harvest_id
  left join farm_business fb on fb.farm_id = o.farm_id
  left join lateral (
    select string_agg(l.qty || ' × ' || l.description, ', ' order by l.sort, l.created_at) as items,
           sum(l.qty) filter (where l.for_butcher)                as packs,
           sum(l.qty * l.size_kg)                                 as kg,
           sum(l.actual_kg)                                       as actual_kg,
           sum(l.qty * l.cartons)                                 as cartons,
           sum(l.qty * l.unit_cents - l.discount_cents)           as goods_cents,
           sum(round((l.qty * l.unit_cents - l.discount_cents) * l.gst_rate / 100.0)) as gst_cents,
           sum(l.qty * coalesce(pr.deposit_cents, 0))             as deposit_cents,
           count(*) filter (where l.for_butcher and not l.packed) as unpacked
      from order_line l
      left join product_option po on po.id = l.product_option_id
      left join product pr        on pr.id = po.product_id
     where l.order_id = o.id) t on true
  left join lateral (
    select sum(amount_cents) as paid_cents from order_payment p where p.order_id = o.id) p on true
  left join lateral (
    select string_agg(i.invoice_no::text, ', ' order by i.invoice_no) as invoices
      from invoice i where i.order_id = o.id and not i.void) i on true;

-- ------------------------------------------------------------
-- queue_order_mail(): as 85; a delivery is told the day it is expected
-- ------------------------------------------------------------

create or replace function queue_order_mail(p_order uuid, p_customer boolean, p_notice boolean,
                                            p_to text default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  o       v_order%rowtype;
  f       farm%rowtype;
  h       harvest%rowtype;
  v_first text;
  v_who   text;
  it_t    text;      -- the lines, as text
  it_h    text;      -- and as a list
  it_r    text;      -- and as rows, for the customer's email
  body    text;      -- the customer's email, inside its card
  v_cut   boolean;
  steps   text[];
  v_when  text;
  v_place text;
  addr    text;
  v_ful   text;
  t       text;
  hh      text;
  mid     uuid;
  nid     uuid;
  p0      constant text := '<p style="margin:0 0 14px">';
  li      constant text := '<li style="margin:0 0 4px">';
  -- The customer's email: a section's heading, a table of rows, a tinted panel.
  h2      constant text := '<p style="margin:26px 0 10px;font-family:Georgia,''Times New Roman'',serif;'
                        || 'font-size:20px;line-height:1.3;font-weight:bold;color:#16211b">';
  tbl     constant text := '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" '
                        || 'style="width:100%;border-collapse:collapse;font-size:16px;line-height:1.5';
  box     constant text := '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" '
                        || 'style="width:100%;border-collapse:collapse;margin:18px 0 0"><tr>'
                        || '<td style="padding:12px 16px;background:#f3f6f1;border-left:4px solid #1d5c33;'
                        || 'font-size:15px;line-height:1.5;color:#2b352f">';
  box_end constant text := '</td></tr></table>';
  dot     constant text := '<span style="display:inline-block;width:24px;height:24px;line-height:24px;'
                        || 'border-radius:12px;background:#1d5c33;color:#ffffff;font-size:13px;'
                        || 'font-weight:bold;text-align:center">';
begin
  select * into o from v_order where id = p_order;
  if not found then
    raise exception 'No such order';
  end if;
  select * into f from farm where id = o.farm_id;
  if o.harvest_id is not null then
    select * into h from harvest where id = o.harvest_id;
  end if;

  v_who   := case when o.source = 'web' then o.to_name else o.customer_name end;
  v_first := split_part(btrim(v_who), ' ', 1);

  select string_agg(l.qty || ' × ' || l.description || coalesce(' — ' || a.txt, ''),
                    E'\n' order by l.sort, l.created_at),
         string_agg(li || l.qty || ' &times; ' || html_esc(l.description)
                       || coalesce(' &mdash; ' || html_esc(a.txt), '') || '</li>',
                    '' order by l.sort, l.created_at),
         string_agg('<tr><td style="padding:10px 0;border-top:1px solid #dfe4dc"><b style="color:#16211b">'
                       || l.qty || ' &times; ' || html_esc(l.description) || '</b>'
                       || coalesce('<br><span style="font-size:14px;color:#5b665f">' || html_esc(a.txt)
                                   || '</span>', '') || '</td></tr>',
                    '' order by l.sort, l.created_at),
         coalesce(bool_or(l.for_butcher), false)
    into it_t, it_h, it_r, v_cut
    from order_line l
    left join lateral (
      select string_agg(e.k || ': ' || e.v, ', ') as txt
        from jsonb_each_text(case when jsonb_typeof(l.answers) = 'object' then l.answers
                                  else '{}'::jsonb end) as e(k, v)) a on true
   where l.order_id = o.id;

  steps := array[
    case when o.deposit_cents > 0 and o.paid_cents < o.deposit_cents
         then 'We’ll email an invoice for the deposit (' || money_text(o.deposit_cents)
              || ') with payment details. There is nothing to pay online.'
         else 'We’ll email an invoice with payment details. There is nothing to pay online.' end];
  if v_cut then
    steps := steps || 'Once your order is butchered and packed we confirm the weights and invoice the balance.'::text;
  end if;

  if o.fulfilment = 'delivery' then
    v_when := case
        when o.deliver_on is not null then 'Delivery: ' || day_text(o.deliver_on) || '.'
        -- (88) the carrier's first run to their address once deliveries start
        when o.expected_on is not null then
          'Delivery: expected ' || day_text(o.expected_on)
          || '. We’ll let you know if the carrier’s schedule changes that.'
        when h.delivery_on is not null or h.interstate_on is not null then
          btrim(coalesce('Delivery: from ' || day_text(h.delivery_on)
                         || ' (the day depends on your area).', '')
             || coalesce(' Interstate deliveries: from ' || day_text(h.interstate_on) || '.', ''))
        else 'We’ll be in touch to confirm your delivery date.' end
      || case when o.delivery_fee_cents = 0
              then ' The delivery fee depends on where you are and is confirmed on your invoice.'
              else '' end;
    addr := concat_ws(E'\n', o.to_name, nullif(o.to_street, ''),
              nullif(concat_ws(' ', nullif(o.to_suburb, ''), nullif(o.to_state, ''), nullif(o.to_postcode, '')), ''),
              'Instructions: ' || nullif(o.ship_instructions, ''));
  elsif o.fulfilment = 'pickup_farm' then
    v_when := coalesce('Local pick-up: ' || day_text(h.pickup_on) || '. ', '')
           || 'We’ll be in touch to arrange where and when to pick up from us.';
  else
    v_place := coalesce(nullif(h.pickup_place, ''), nullif(h.butcher_name, ''), 'the butcher');
    v_when := case when h.pickup_on is not null
                   then 'Pick-up: ' || day_text(h.pickup_on) || ', from ' || v_place || '.'
                   else 'We’ll be in touch to confirm when your order is ready to pick up from ' || v_place || '.' end;
  end if;
  steps := steps || v_when;

  if p_customer then
    if coalesce(nullif(btrim(p_to), ''), nullif(o.customer_email, '')) is null then
      raise exception '% has no email address', o.customer_name;
    end if;
    t := 'Hi ' || v_first || ',' || E'\n\n'
      || 'Thank you — we’ve got your order. Your reference is ' || o.ref || '.' || E'\n\n'
      || coalesce(it_t || E'\n\n', '')
      || 'What happens next' || E'\n'
      || (select string_agg(x.n || '. ' || x.s, E'\n' order by x.n)
            from unnest(steps) with ordinality as x(s, n)) || E'\n\n'
      || coalesce('Delivering to:' || E'\n' || addr || E'\n\n', '')
      || coalesce('Your note: ' || nullif(o.customer_note, '') || E'\n\n', '')
      || 'Questions? Reply to this email and mention ' || o.ref || '.' || E'\n\n'
      || mail_sign(o.farm_id, false);
    -- The same words as the text above, in the farm's card (mail_card):
    -- what was ordered, what happens next as numbered steps, then where
    -- it is going and the customer's own note, each in a panel.
    body := coalesce(replace(h2, 'margin:26px 0 10px', 'margin:0 0 10px') || 'Your order</p>'
                     || tbl || ';border-bottom:1px solid #dfe4dc">' || it_r || '</table>', '')
      || case when it_r is null then replace(h2, 'margin:26px 0 10px', 'margin:0 0 10px') else h2 end
      || 'What happens next</p>'
      || tbl || '">'
      || (select string_agg('<tr><td width="36" valign="top" style="width:36px;padding:6px 0">'
                            || dot || x.n || '</span></td>'
                            || '<td valign="top" style="padding:6px 0">' || html_esc(x.s) || '</td></tr>',
                            '' order by x.n)
            from unnest(steps) with ordinality as x(s, n)) || '</table>'
      || coalesce(box || '<b style="color:#16211b">Delivering to</b><br>'
                      || replace(html_esc(addr), E'\n', '<br>') || box_end, '')
      || coalesce(box || '<b style="color:#16211b">Your note</b><br>'
                      || replace(html_esc(nullif(o.customer_note, '')), E'\n', '<br>') || box_end, '')
      || '<p style="margin:22px 0 14px">Questions? Reply to this email and mention <b>'
      || html_esc(o.ref) || '</b>.</p>';
    hh := mail_card(o.farm_id,
                    'Your reference is ' || o.ref || '. Here is what happens next.',
                    'Thank you' || coalesce(', ' || nullif(v_first, ''), ''),
                    'We&rsquo;ve got your order. Your reference is <b>' || html_esc(o.ref) || '</b>.',
                    body);
    mid := mail_put(o.farm_id, 'order', o.id, null,
                    coalesce(nullif(btrim(p_to), ''), o.customer_email), v_who, null,
                    'Your ' || f.name || ' order ' || o.ref, t, hh);
  end if;

  if p_notice then
    v_ful := case o.fulfilment when 'delivery' then 'Delivery'
                               when 'pickup_farm' then 'Pick-up — from us'
                               else 'Pick-up — butcher' end;
    t := 'A new order came in from the website.' || E'\n\n'
      || o.ref || ' · ' || v_who || E'\n'
      || concat_ws(' · ', nullif(o.customer_email, ''), nullif(o.to_phone, '')) || E'\n\n'
      || coalesce(it_t || E'\n\n', '')
      || v_ful || ' · ' || coalesce('harvest ' || h.code, 'not on a harvest yet') || E'\n'
      || coalesce(addr || E'\n', '')
      || coalesce(E'\n' || 'Their note: ' || nullif(o.customer_note, '') || E'\n', '')
      || coalesce(E'\n' || 'Open it: https://' || nullif(f.hostname, '') || '/sales#order/' || o.id || E'\n', '')
      || E'\n' || 'Replying to this email writes to ' || v_first || '.';
    hh := mail_frame(o.farm_id,
         p0 || 'A new order came in from the website.</p>'
      || p0 || '<b>' || html_esc(o.ref) || ' · ' || html_esc(v_who) || '</b><br>'
            || html_esc(concat_ws(' · ', nullif(o.customer_email, ''), nullif(o.to_phone, ''))) || '</p>'
      || coalesce('<ul style="margin:0 0 18px;padding-left:20px">' || it_h || '</ul>', '')
      || p0 || '<b>' || html_esc(v_ful) || '</b> · '
            || html_esc(coalesce('harvest ' || h.code, 'not on a harvest yet'))
            || coalesce('<br>' || replace(html_esc(addr), E'\n', '<br>'), '') || '</p>'
      || coalesce(p0 || '<b>Their note</b><br>'
                     || replace(html_esc(nullif(o.customer_note, '')), E'\n', '<br>') || '</p>', '')
      || coalesce(p0 || '<a href="https://' || html_esc(nullif(f.hostname, '')) || '/sales#order/' || o.id
                     || '">Open the order</a></p>', '')
      || p0 || 'Replying to this email writes to ' || html_esc(v_first) || '.</p>',
      false);
    nid := mail_put(o.farm_id, 'order_notice', o.id, null,
                    (select b.email from farm_business b where b.farm_id = o.farm_id), f.name,
                    o.customer_email,
                    'New website order ' || o.ref || ' — ' || v_who, t, hh);
  end if;
  return coalesce(mid, nid);     -- the customer's, if both
end $$;

-- ------------------------------------------------------------
-- place_order(): as 77; the answer carries the expected day
-- ------------------------------------------------------------

create or replace function place_order(p_farm text, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  fid     uuid;
  cid     uuid;
  oid     uuid;
  hid     uuid;
  ono     int;
  n       int;
  n_ok    int;
  kinds   text[];
  dep     int;
  need    int;     -- boxes this order would take from a harvest
  mailed  boolean := false;
  v_name  text := btrim(coalesce(p ->> 'name', ''));
  v_email text := lower(btrim(coalesce(p ->> 'email', '')));
  v_phone text := btrim(coalesce(p ->> 'phone', ''));
  v_ful   text := coalesce(nullif(p ->> 'fulfilment', ''), 'pickup_butcher');
  v_street text := nullif(btrim(coalesce(p ->> 'street', '')), '');
  v_suburb text := nullif(btrim(coalesce(p ->> 'suburb', '')), '');
  v_state  text := nullif(upper(btrim(coalesce(p ->> 'state', ''))), '');
  v_pc     text := nullif(btrim(coalesce(p ->> 'postcode', '')), '');
begin
  select id into fid from farm where slug = p_farm;
  if fid is null then
    raise exception 'Unknown shop';
  end if;

  -- The trap. Looks like success; writes nothing.
  if coalesce(p ->> 'website', '') <> '' then
    return jsonb_build_object('ref', 'BF-0000', 'deposit_cents', 0);
  end if;

  if length(v_name) < 2 or length(v_name) > 120 then
    raise exception 'Please tell us your name';
  end if;
  if length(v_email) > 200 or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'That email address does not look right';
  end if;
  if length(v_phone) < 6 or length(v_phone) > 40 then
    raise exception 'Please give us a phone number';
  end if;
  if v_ful not in ('pickup_farm', 'pickup_butcher', 'delivery') then
    raise exception 'Pick-up or delivery?';
  end if;
  if v_ful = 'delivery' and (v_street is null or v_suburb is null or v_state is null or v_pc is null) then
    raise exception 'For delivery we need the full address';
  end if;
  if length(coalesce(p ->> 'note', '')) > 2000 or length(coalesce(v_street, '')) > 200
     or length(coalesce(v_suburb, '')) > 100 or length(coalesce(v_pc, '')) > 10
     or length(coalesce(p ->> 'company', '')) > 120 or length(coalesce(p ->> 'instructions', '')) > 500 then
    raise exception 'One of those answers is too long';
  end if;
  if jsonb_typeof(p -> 'items') is distinct from 'array' then
    raise exception 'Nothing was ordered';
  end if;

  select count(*), count(pr.id),
         array_agg(distinct pr.kind) filter (where pr.from_harvest),
         coalesce(sum(w.qty * pr.deposit_cents), 0),
         coalesce(sum(w.qty * greatest(o.cartons, 1)) filter (where pr.from_harvest), 0)
    into n, n_ok, kinds, dep, need
    from (select (x ->> 'option_id')::uuid as option_id,
                 least(greatest(coalesce((x ->> 'qty')::int, 1), 1), 20) as qty
            from jsonb_array_elements(p -> 'items') as t(x)) w
    left join product_option o on o.id = w.option_id and o.farm_id = fid and o.active
    left join product pr       on pr.id = o.product_id and pr.active;
  if n = 0 or n > 20 then
    raise exception 'Nothing was ordered';
  end if;
  if n_ok <> n then
    raise exception 'Something in that order is no longer available. Please refresh the page and try again.';
  end if;

  if (select count(*) from customer_order o join customer c on c.id = o.customer_id
       where o.farm_id = fid and o.source = 'web' and lower(c.email) = v_email
         and o.created_at > now() - interval '1 hour') >= 5
     or (select count(*) from customer_order o
          where o.farm_id = fid and o.source = 'web'
            and o.created_at > now() - interval '1 hour') >= 40 then
    raise exception 'We could not take that order just now. Please email us instead.';
  end if;

  select id into cid from customer
   where farm_id = fid and lower(email) = v_email
   order by created_at limit 1;
  if cid is null then
    insert into customer (farm_id, name, company, email, phone, street, suburb, state, postcode, source)
    values (fid, v_name, nullif(btrim(coalesce(p ->> 'company', '')), ''), v_email, v_phone,
            v_street, v_suburb, v_state, v_pc, 'web')
    returning id into cid;
  end if;

  -- One kind of pack: it goes on that kind's open harvest. Beef and
  -- lamb together, or nothing open: left for a person to place.
  -- (77) ...with room for it. A harvest whose balance is not known
  -- yet has room; a full one is passed over, as a closed one is.
  if array_length(kinds, 1) = 1 then
    -- Two orders in the same instant must not both take the last box.
    perform pg_advisory_xact_lock(hashtext('harvest_room'), hashtext(fid::text));
    select h.id into hid
      from harvest h
      join v_harvest_balance b on b.id = h.id
     where h.farm_id = fid and h.kind = kinds[1] and h.status = 'open'
       and (b.boxes is null or b.boxes_left >= need)
     order by h.harvest_on limit 1;
  end if;

  insert into customer_order (farm_id, customer_id, harvest_id, source, status, fulfilment,
                              ship_name, ship_phone, ship_street, ship_suburb, ship_state,
                              ship_postcode, ship_instructions, customer_note)
  values (fid, cid, hid, 'web', 'new', v_ful, v_name, v_phone, v_street, v_suburb, v_state, v_pc,
          nullif(btrim(coalesce(p ->> 'instructions', '')), ''),
          nullif(btrim(coalesce(p ->> 'note', '')), ''))
  returning id, order_no into oid, ono;

  insert into order_line (order_id, product_option_id, description, qty, size_kg, unit_cents,
                          gst_rate, cartons, for_butcher, answers, sort)
  select oid, o.id, o.name, w.qty, o.size_kg, o.price_cents, pr.gst_rate, o.cartons,
         pr.from_harvest, answers_for(pr.questions, w.answers), w.ord
    from (select (x ->> 'option_id')::uuid as option_id,
                 least(greatest(coalesce((x ->> 'qty')::int, 1), 1), 20) as qty,
                 x -> 'answers' as answers, ord
            from jsonb_array_elements(p -> 'items') with ordinality as t(x, ord)) w
    join product_option o on o.id = w.option_id
    join product pr       on pr.id = o.product_id;

  -- The emails come last and in a block of their own: whatever goes
  -- wrong in writing them is undone alone, and the order stands.
  begin
    if (select b.email_web_orders and coalesce(b.email, '') <> ''
          from farm_business b where b.farm_id = fid) then
      perform queue_order_mail(oid, true, true);
      mailed := true;
    end if;
  exception when others then
    mailed := false;
  end;

  return jsonb_build_object(
    'ref', order_ref((select order_prefix from farm_business where farm_id = fid), ono),
    'deposit_cents', dep,
    'harvest', (select jsonb_build_object('pickup_on', h.pickup_on, 'delivery_on', h.delivery_on,
                                          'interstate_on', h.interstate_on, 'pickup_place', h.pickup_place)
                  from harvest h where h.id = hid),
    -- (88) the day the carrier's schedule gives a delivery, for the thank-you page
    'expected_on', (select v.expected_on from v_order v where v.id = oid),
    'emailed', mailed);
end $$;

-- ------------------------------------------------------------
-- butcher_delivery(): as 79; each delivery carries the expected day
-- ------------------------------------------------------------

create or replace function butcher_delivery(p_harvest uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  fid   uuid := current_farm();
  role  text := my_role()::text;
  h     harvest;
  files jsonb := '[]'::jsonb;
begin
  if fid is null or role is null then
    raise exception 'Sign in first';
  end if;
  select * into h from harvest where id = p_harvest and farm_id = fid;
  if not found or (role = 'butcher' and h.butcher_released_at is null) then
    raise exception 'That harvest is not available';
  end if;

  -- The label files: whatever is in this harvest's folder, oldest first.
  -- The name shown is the file's own, without the stamp put in front of
  -- it to keep two uploads of "labels.pdf" apart.
  if to_regclass('storage.objects') is not null then
    select coalesce(jsonb_agg(jsonb_build_object(
             'path', o.name,
             'name', regexp_replace(split_part(o.name, '/', 3), '^[0-9]{10,}-', ''),
             'size', (o.metadata->>'size')::bigint,
             'type', o.metadata->>'mimetype',
             'added_at', o.created_at) order by o.created_at), '[]'::jsonb)
      into files
      from storage.objects o
     where o.bucket_id = 'harvest-files'
       and o.name like fid::text || '/' || h.id::text || '/%';
  end if;

  return jsonb_build_object(
    'role', role,
    'farm', (select jsonb_build_object('id', f.id, 'name', f.name, 'phone', b.phone, 'email', b.email,
                                       'order_prefix', coalesce(b.order_prefix, 'BF'))
               from farm f left join farm_business b on b.farm_id = f.id
              where f.id = fid),
    'harvest', jsonb_build_object(
      'id', h.id, 'code', h.code, 'kind', h.kind, 'title', h.title,
      'pickup_on', h.pickup_on, 'delivery_on', h.delivery_on,
      'collect_on', h.collect_on, 'collect_row', h.collect_row,
      'released', h.butcher_released_at is not null),
    -- Where and when the carrier collects, if that is a row of the
    -- manifest: ticked, the place complete, and a day to do it on.
    'collect', (
      select jsonb_build_object(
               'name', b.collect_name, 'street', b.collect_street, 'suburb', b.collect_suburb,
               'state', b.collect_state, 'postcode', b.collect_postcode,
               'window', coalesce(nullif(b.collect_window, ''), '11:00-18:00'),
               'note', coalesce(nullif(b.collect_note, ''), 'Pick up from ' || b.collect_name),
               'on', coalesce(h.collect_on, h.pickup_on),
               'zone', (select z.zone from v_delivery_postcode z
                         where z.farm_id = fid and z.postcode = b.collect_postcode
                         order by z.carrier limit 1))
        from farm_business b
       where b.farm_id = fid and h.collect_row
         and coalesce(h.collect_on, h.pickup_on) is not null
         and nullif(b.collect_name, '') is not null and nullif(b.collect_street, '') is not null
         and nullif(b.collect_suburb, '') is not null and nullif(b.collect_state, '') is not null
         and nullif(b.collect_postcode, '') is not null),
    'deliveries', coalesce((
      select jsonb_agg(to_jsonb(d) order by d.order_no)
        from (select v.order_no, v.ref, v.carrier_ref, v.to_name, v.to_phone, v.customer_email,
                     v.to_street, v.to_suburb, v.to_state, v.to_postcode,
                     v.ship_type, v.ship_instructions, v.deliver_on, v.expected_on,
                     v.cartons, v.kg, v.carrier_no, v.tracking_url,
                     (select z.zone from v_delivery_postcode z
                       where z.farm_id = fid and z.postcode = v.to_postcode
                       order by z.carrier limit 1) as zone
                from v_order v
               where v.farm_id = fid and v.harvest_id = h.id
                 and v.fulfilment = 'delivery' and v.status <> 'cancelled') d), '[]'::jsonb),
    'files', files);
end $$;

revoke execute on function butcher_delivery(uuid) from public, anon;
grant  execute on function butcher_delivery(uuid) to authenticated;

notify pgrst, 'reload schema';
