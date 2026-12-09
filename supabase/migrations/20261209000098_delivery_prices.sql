-- ============================================================
-- 98. What a delivery costs, from the start.
--
-- A delivery's fee was nothing until someone typed it. The website said
-- "the delivery fee depends on where you are and is confirmed on your
-- invoice", the order arrived with no fee on it, and the first invoice
-- went out without one. The carrier's card (91, 94) estimates what a
-- delivery costs the farm; it was never a price a customer could be
-- shown before ordering.
--
-- The farm now has a price list of its own, in farm_business, typed in
-- Sales -> Settings like the letterhead and never in the repo: a price
-- for the first box and one for each box after it, for the carrier's
-- zones the farm calls metro (delivery_metro_zones, by the carrier's
-- Zone ID) and for anywhere else on the carrier's schedule. They are
-- what the customer pays, GST included, because they are what the
-- website shows; every other figure in farm_business is ex GST. A farm
-- that types none is as it was.
--
-- delivery_price()    the price of a delivery, from where it is going
--                     and the boxes it fills. The place is found as
--                     expected_delivery_on() finds it (88): the
--                     suburb's own rows of the schedule, else its
--                     postcode's. It is metro only if every one of
--                     those is a metro zone. A place the carrier does
--                     not go to has no price, and neither has a
--                     delivery of no boxes (pies fill none). Hands back
--                     the price, and the fee that goes on the order,
--                     which is ex GST (fee_ex_gst()).
-- delivery_quote()    the same for someone with no login, from what
--                     they would send place_order(), so the website
--                     shows the price as the address goes in. The shop
--                     front's fifth function.
-- shop_front()        says the price list, for the website to print.
--                     77's, replaced whole.
-- place_order()       a delivery arrives with that fee on it, and the
--                     answer carries the price for the thank-you page.
--                     96's, replaced whole.
-- queue_order_mail()  the confirmation says the fee, and that it may
--                     change. 88's, replaced whole.
-- mail_invoice()      an invoice at the deposit stage says the same of
--                     its shipping. 89's, replaced whole.
--
-- It is where a delivery starts and no more. The fee is still the
-- figure on the order: Sales can type another, the carrier's card still
-- estimates what the delivery will cost, and the customer is told the
-- price may change. No order that already exists is touched.
--
-- Safe to run more than once.
-- ============================================================

-- ------------------------------------------------------------
-- The price list
-- ------------------------------------------------------------

alter table farm_business
  add column if not exists delivery_metro_zones       text,
  add column if not exists delivery_metro_cents       int check (delivery_metro_cents >= 0),
  add column if not exists delivery_metro_extra_cents int check (delivery_metro_extra_cents >= 0),
  add column if not exists delivery_else_cents        int check (delivery_else_cents >= 0),
  add column if not exists delivery_else_extra_cents  int check (delivery_else_extra_cents >= 0);

comment on column farm_business.delivery_metro_zones is
  'The carrier''s zones charged the metro price, by Zone ID as delivery_zone has it, with commas between. Blank: nowhere is metro (98).';
comment on column farm_business.delivery_metro_cents is
  'What the customer pays for a delivery of one box to a metro zone, GST INCLUDED: the farm''s price list, shown on the website, and what a new delivery starts with. Unlike carrier_*, which are the carrier''s charges ex GST (98).';
comment on column farm_business.delivery_metro_extra_cents is
  'Each box after the first, to a metro zone, GST included. Blank: the first box''s price again.';
comment on column farm_business.delivery_else_cents is
  'One box to anywhere else on the carrier''s schedule, GST included. Blank: no price, and the fee is typed.';
comment on column farm_business.delivery_else_extra_cents is
  'Each box after the first, anywhere else, GST included. Blank: the first box''s price again.';

-- ------------------------------------------------------------
-- From a price the customer is told to the fee on the order
--
-- An order's fee is ex GST and v_order puts 10% back on it, rounded. So
-- the fee is the figure that comes back to the price. A few prices
-- cannot be reached to the cent ($60.00 is one: 54.54 comes to 59.99
-- and 54.55 to 60.01); those come out a cent under, never over.
-- ------------------------------------------------------------

create or replace function fee_ex_gst(p_inc_cents int) returns int
language sql immutable set search_path = public as $$
  select (case when x.c + round(x.c * 0.10) > p_inc_cents then x.c - 1 else x.c end)::int
    from (select round(p_inc_cents / 1.1) as c) x
$$;

comment on function fee_ex_gst(int) is
  'The ex GST fee whose 10% brings it back to a GST-inclusive price; a cent under where no figure does (98).';

revoke execute on function fee_ex_gst(int) from public, anon;
grant  execute on function fee_ex_gst(int) to authenticated, service_role;

-- ------------------------------------------------------------
-- delivery_price(): what the farm charges for a delivery
-- ------------------------------------------------------------

create or replace function delivery_price(p_farm uuid, p_postcode text, p_suburb text, p_boxes int) returns jsonb
language sql stable set search_path = public as $$
  with biz as (
    select b.delivery_metro_cents as metro, coalesce(b.delivery_metro_extra_cents, b.delivery_metro_cents) as metro_extra,
           b.delivery_else_cents  as other, coalesce(b.delivery_else_extra_cents, b.delivery_else_cents)   as other_extra,
           array(select lower(btrim(m))
                   from unnest(string_to_array(coalesce(b.delivery_metro_zones, ''), ',')) as m
                  where btrim(m) <> '') as metro_zones
      from farm_business b
     where b.farm_id = p_farm
  ), place as (
    -- The carrier's rows for the place, found as expected_delivery_on()
    -- finds them (88): the suburb's own where the schedule names it,
    -- else every row of the postcode.
    select z.zone
      from delivery_zone z
     where z.farm_id = p_farm
       and z.postcode = btrim(coalesce(p_postcode, ''))
       and (lower(z.suburb) = lower(btrim(coalesce(p_suburb, '')))
            or not exists (select 1 from delivery_zone s
                            where s.farm_id = p_farm and s.postcode = z.postcode
                              and lower(s.suburb) = lower(btrim(coalesce(p_suburb, '')))))
  ), spot as (
    -- Metro only if it is all metro: a postcode half in and half out,
    -- with a suburb the schedule does not name, is charged as outside.
    select string_agg(distinct pl.zone, ' / ') as zone,
           bool_and(lower(btrim(pl.zone)) = any (b.metro_zones)) and b.metro is not null as is_metro,
           b.metro, b.metro_extra, b.other, b.other_extra
      from place pl cross join biz b
     group by b.metro, b.metro_extra, b.other, b.other_extra
  ), priced as (
    select s.zone, s.is_metro as metro,
           case when s.is_metro then s.metro + s.metro_extra * (p_boxes - 1)
                else s.other + s.other_extra * (p_boxes - 1) end as cents
      from spot s
     where p_boxes >= 1
  )
  select jsonb_build_object('cents', p.cents, 'fee_cents', fee_ex_gst(p.cents),
                            'boxes', p_boxes, 'metro', p.metro, 'zone', p.zone)
    from priced p
   where p.cents is not null
$$;

comment on function delivery_price(uuid, text, text, int) is
  'The farm''s price for a delivery of so many boxes to a suburb: cents (GST included), fee_cents (what goes on the order, ex GST), whether it is metro, and the carrier''s zone. Null where the farm has no price for it: no price list, a place off the carrier''s schedule, no boxes (98).';

revoke execute on function delivery_price(uuid, text, text, int) from public, anon;
grant  execute on function delivery_price(uuid, text, text, int) to authenticated, service_role;

-- ------------------------------------------------------------
-- delivery_quote(): the same, for the website
--
-- Takes what place_order() takes and counts the boxes as it does, so
-- the price on the order form is the price on the order.
-- ------------------------------------------------------------

create or replace function delivery_quote(p_farm text, p jsonb) returns jsonb
language sql stable security definer set search_path = public as $$
  select delivery_price(f.id, left(p ->> 'postcode', 10), left(p ->> 'suburb', 100),
           (select coalesce(sum(w.qty * o.cartons), 0)::int
              from (select (x ->> 'option_id')::uuid as option_id,
                           least(greatest(coalesce((x ->> 'qty')::int, 1), 1), 20) as qty
                      from jsonb_array_elements(case when jsonb_typeof(p -> 'items') = 'array'
                                                     then p -> 'items' else '[]'::jsonb end) as t(x)
                     limit 20) w
              join product_option o on o.id = w.option_id and o.farm_id = f.id and o.active
              join product pr       on pr.id = o.product_id and pr.active))
    from farm f
   where f.slug = p_farm
$$;

comment on function delivery_quote(text, jsonb) is
  'What the farm charges to deliver an order not yet placed: {postcode, suburb, items: [{option_id, qty}]}. Callable with no login; says a price and nothing else (98).';

revoke execute on function delivery_quote(text, jsonb) from public;
grant  execute on function delivery_quote(text, jsonb) to anon, authenticated;

-- ------------------------------------------------------------
-- shop_front(): as 77; and the farm's delivery prices
-- ------------------------------------------------------------

create or replace function shop_front(p_farm text) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'farm', jsonb_build_object('name', f.name, 'email', b.email, 'phone', b.phone),
    -- (98) What a delivery costs, GST included, where the farm has a price list.
    -- An extra box with no price of its own is the first box's price again.
    'delivery', case when b.delivery_metro_cents is not null or b.delivery_else_cents is not null then
      jsonb_build_object(
        'metro_zones', (select coalesce(jsonb_agg(btrim(m)), '[]'::jsonb)
                          from unnest(string_to_array(coalesce(b.delivery_metro_zones, ''), ',')) as m
                         where btrim(m) <> ''),
        'metro_cents', b.delivery_metro_cents,
        'metro_extra_cents', coalesce(b.delivery_metro_extra_cents, b.delivery_metro_cents),
        'else_cents', b.delivery_else_cents,
        'else_extra_cents', coalesce(b.delivery_else_extra_cents, b.delivery_else_cents)) end,
    'products', coalesce((
      select jsonb_agg(jsonb_build_object(
               'slug', p.slug, 'name', p.name, 'kind', p.kind, 'summary', p.summary,
               'description', p.description, 'image_url', p.image_url,
               'deposit_cents', p.deposit_cents, 'local_only', p.local_only,
               'from_harvest', p.from_harvest,
               'questions', coalesce(p.questions, '[]'::jsonb),
               'options', coalesce((
                 select jsonb_agg(jsonb_build_object(
                          'id', o.id, 'name', o.name, 'label', o.label,
                          'size_kg', o.size_kg, 'price_cents', o.price_cents,
                          'cartons', greatest(o.cartons, 1))
                        order by o.sort, o.price_cents)
                   from product_option o
                  where o.product_id = p.id and o.active), '[]'::jsonb))
             order by p.sort, p.name)
        from product p
       where p.farm_id = f.id and p.active), '[]'::jsonb),
    'harvests', coalesce((
      select jsonb_agg(jsonb_build_object(
               'code', h.code, 'kind', h.kind, 'status', h.status,
               'harvest_on', h.harvest_on, 'pickup_on', h.pickup_on,
               'delivery_on', h.delivery_on, 'interstate_on', h.interstate_on,
               'interstate_note', h.interstate_note,
               'pickup_place', h.pickup_place, 'pickup_hours', h.pickup_hours,
               -- The balance (77), in boxes. Never below nought here: the
               -- public is told there is none left, not by how much we are over.
               'head', h.head, 'per_head', b.per_head, 'box_kg', b.box_kg,
               'boxes', b.boxes, 'left_boxes', greatest(b.boxes_left, 0),
               'left_kg', case when coalesce(h.capacity_kg, h.carcass_kg * h.retail_ratio) is null then null
                               else greatest(coalesce(h.capacity_kg, round(h.carcass_kg * h.retail_ratio))
                                 - coalesce((select sum(l.qty * l.size_kg)
                                               from order_line l
                                               join customer_order o on o.id = l.order_id
                                              where o.harvest_id = h.id and o.status <> 'cancelled'), 0), 0)
                          end)
             order by h.harvest_on)
        from harvest h
        join v_harvest_balance b on b.id = h.id
       where h.farm_id = f.id
         and h.status in ('planned', 'open', 'closed')
         and coalesce(h.pickup_on, h.harvest_on) >= farm_today() - 7), '[]'::jsonb))
    from farm f
    left join farm_business b on b.farm_id = f.id
   where f.slug = p_farm
$$;

-- ------------------------------------------------------------
-- place_order(): as 96; a delivery arrives with the farm's price on it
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
  dep     int;
  n_box   int;     -- (98) the boxes the order fills, as v_order counts its cartons
  v_price jsonb;   -- (98) the farm's price for this delivery, if it has one
  k       record;  -- a kind of pack in the order: what to call it, the boxes of it
  v_h     uuid;    -- the harvest that kind would go on
  n_kinds int := 0;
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
         coalesce(sum(w.qty * pr.deposit_cents), 0),
         coalesce(sum(w.qty * o.cartons), 0)
    into n, n_ok, dep, n_box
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

  -- (96) Each kind of pack cut from a harvest needs a harvest to go on:
  -- open, still one the website shows, and with room for these boxes
  -- (77: a harvest whose balance is not known yet has room). Without
  -- one the order is refused, and nothing is written.
  -- Two orders in the same instant must not both take the last box.
  perform pg_advisory_xact_lock(hashtext('harvest_room'), hashtext(fid::text));
  for k in
    select pr.kind, lower(min(pr.name)) as called,
           sum(w.qty * greatest(o.cartons, 1))::int as need
      from (select (x ->> 'option_id')::uuid as option_id,
                   least(greatest(coalesce((x ->> 'qty')::int, 1), 1), 20) as qty
              from jsonb_array_elements(p -> 'items') as t(x)) w
      join product_option o on o.id = w.option_id
      join product pr       on pr.id = o.product_id
     where pr.from_harvest
     group by pr.kind
  loop
    select h.id into v_h
      from harvest h
      join v_harvest_balance b on b.id = h.id
     where h.farm_id = fid and h.kind = k.kind and h.status = 'open'
       and coalesce(h.pickup_on, h.harvest_on) >= farm_today() - 7
       and (b.boxes is null or b.boxes_left >= k.need)
     order by h.harvest_on limit 1;
    if v_h is null then
      if exists (select 1
                   from harvest h
                   join v_harvest_balance b on b.id = h.id
                  where h.farm_id = fid and h.kind = k.kind and h.status = 'open'
                    and coalesce(h.pickup_on, h.harvest_on) >= farm_today() - 7
                    and b.boxes_left > 0) then
        raise exception 'There is not enough % left on this harvest for that order. Please refresh the page to see what is still available.', k.called;
      end if;
      raise exception 'We are not taking % orders at the moment. Please refresh the page: you can leave your email there and we will tell you when the next harvest opens.', k.called;
    end if;
    n_kinds := n_kinds + 1;
    hid := v_h;
  end loop;
  -- One kind of pack: it goes on that harvest. Beef and lamb together
  -- have a harvest each, and the order is left for a person to place.
  if n_kinds <> 1 then
    hid := null;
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

  -- (98) A delivery starts with the farm's price for where it is going and
  -- the boxes it fills, where the farm has one. It is a starting figure:
  -- Sales can change it, and the customer is told that it may change.
  if v_ful = 'delivery' then
    v_price := delivery_price(fid, v_pc, v_suburb, n_box);
  end if;

  insert into customer_order (farm_id, customer_id, harvest_id, source, status, fulfilment,
                              ship_name, ship_phone, ship_street, ship_suburb, ship_state,
                              ship_postcode, ship_instructions, customer_note, delivery_fee_cents)
  values (fid, cid, hid, 'web', 'new', v_ful, v_name, v_phone, v_street, v_suburb, v_state, v_pc,
          nullif(btrim(coalesce(p ->> 'instructions', '')), ''),
          nullif(btrim(coalesce(p ->> 'note', '')), ''),
          coalesce((v_price ->> 'fee_cents')::int, 0))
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
    -- (98) what the delivery will cost, GST included, if the farm has a price for it
    'delivery_cents', (v_price ->> 'cents')::int,
    'emailed', mailed);
end $$;

-- ------------------------------------------------------------
-- queue_order_mail(): as 88; a delivery is told its fee, and that it may change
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
              -- (98) a fee there from the start is the farm's price, and may yet change
              when o.status in ('new', 'confirmed', 'packed')
              then ' Delivery fee: ' || money_text(o.delivery_fee_cents + round(o.delivery_fee_cents * 0.10))
                   || ' including GST. That is our standard price and is subject to change; your invoice confirms it.'
              else ' Delivery fee: ' || money_text(o.delivery_fee_cents + round(o.delivery_fee_cents * 0.10))
                   || ' including GST.' end;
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
-- mail_invoice(): as 89; shipping at the deposit stage may change
-- ------------------------------------------------------------

create or replace function mail_invoice(p_invoice uuid, p_to text default null,
                                        p_subject text default null, p_message text default null)
returns uuid
language plpgsql security definer set search_path = public as $$
declare
  i      v_invoice%rowtype;
  f      farm%rowtype;
  b      farm_business%rowtype;
  v_msg  text;
  rows_t text;
  rows_h text;
  sums_t text;
  sums_h text;
  t      text;
  hh     text;
  body   text;      -- the email, inside its card
  v_owed text;      -- what is owed and by when, in a line
  v_notes text;     -- (89) what is still to come: the balance, the delivery
  -- A table, the first cell of a line and its figures, the heading over
  -- each, a small label, a tinted panel: the colours are mail_card()'s.
  tbl    constant text := 'width="100%" cellpadding="0" cellspacing="0" style="width:100%;border-collapse:collapse;'
                       || 'font-family:-apple-system,''Segoe UI'',Helvetica,Arial,sans-serif;line-height:1.5;color:#2b352f';
  td0    constant text := 'padding:10px 0;border-bottom:1px solid #dfe4dc;vertical-align:top';
  td     constant text := 'padding:10px 0 10px 14px;border-bottom:1px solid #dfe4dc;vertical-align:top;white-space:nowrap';
  th0    constant text := 'padding:8px 0;border-bottom:2px solid #16211b;font-size:11px;text-transform:uppercase;letter-spacing:.04em;color:#5b665f';
  th     constant text := 'padding:8px 0 8px 14px;border-bottom:2px solid #16211b;font-size:11px;text-transform:uppercase;letter-spacing:.04em;color:#5b665f';
  lab    constant text := 'font-size:11px;text-transform:uppercase;letter-spacing:.04em;color:#5b665f';
  sum_l  constant text := 'width:1%;white-space:nowrap;padding:4px 0;color:#5b665f';
  sum_v  constant text := 'width:1%;white-space:nowrap;padding:4px 0 4px 28px';
  sum_s  constant text := ';padding-top:10px;border-top:2px solid #16211b;font-weight:bold;color:#16211b';
  box    constant text := '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" '
                       || 'style="width:100%;border-collapse:collapse;margin:20px 0 0"><tr>'
                       || '<td style="padding:12px 16px;background:#f3f6f1;border-left:4px solid #1d5c33;'
                       || 'font-size:15px;line-height:1.5;color:#2b352f">';
  box_end constant text := '</td></tr></table>';
begin
  if current_farm() is null or not can_write() then
    raise exception 'Only someone who records for this farm can send its email';
  end if;
  select * into i from v_invoice where id = p_invoice and farm_id = current_farm();
  if not found then
    raise exception 'No such invoice on this farm';
  end if;
  if i.void then
    raise exception 'Invoice % is void', i.invoice_no;
  end if;
  if coalesce(nullif(btrim(p_to), ''), nullif(i.customer_email, '')) is null then
    raise exception '% has no email address', i.customer_name;
  end if;
  select * into f from farm where id = i.farm_id;
  select * into b from farm_business where farm_id = i.farm_id;

  v_msg := coalesce(nullif(btrim(p_message), ''),
    'Hi ' || split_part(btrim(i.customer_name), ' ', 1) || ',' || E'\n\n'
    || 'Thank you for your order. Your invoice is below'
    || case when i.stage = 'deposit' and i.due_now_cents > 0
            then ' — the deposit of ' || money_text(i.due_now_cents) || ' is due'
                 || coalesce(' by ' || to_char(i.due_on, 'DD/MM/YYYY'), '') || '.'
            when i.stage = 'deposit' then '.'
            when i.due_cents > 0
            then ' — ' || money_text(i.due_cents) || ' is due'
                 || coalesce(' by ' || to_char(i.due_on, 'DD/MM/YYYY'), '') || '.'
            else '.' end);

  -- (89) While the order is not marked complete only the deposit is asked
  -- for, and the rest is said to be coming; a delivery with no shipping
  -- line yet says that too.
  v_notes := nullif(concat_ws(E'\n',
    case when i.stage = 'deposit' then 'The balance is invoiced once your order is packed and weighed.' end,
    case when i.delivery_pending then 'Delivery will be added once the delivery company confirms the cost.' end,
    -- (98) shipping on an invoice at the deposit stage is the farm's price, and may yet change
    case when i.stage = 'deposit' and i.shipping_cents > 0
         then 'Shipping is our standard delivery price and is subject to change; your final invoice confirms it.' end), '');

  select string_agg(l.description || E'\n    ' || qty_text(l.qty) || ' × ' || amount_text(l.rate_cents)
                      || ' = ' || amount_text(round(l.qty * l.rate_cents))
                      || case when l.gst_rate > 0 then '  (plus 10% GST)' else '  (GST free)' end,
                    E'\n' order by l.sort),
         -- Four columns, not the printed five: GST sits under the
         -- description, so the amounts still fit on a phone.
         string_agg('<tr><td style="' || td0 || '"><b style="color:#16211b">' || html_esc(l.description) || '</b>'
                      || '<br><span style="font-size:13px;color:#5b665f">'
                      || case when l.gst_rate > 0 then 'plus 10% GST' else 'GST free' end || '</span></td>'
                      || '<td align="right" style="' || td || '">' || qty_text(l.qty) || '</td>'
                      || '<td align="right" style="' || td || '">' || amount_text(l.rate_cents) || '</td>'
                      || '<td align="right" style="' || td || ';color:#16211b">' || amount_text(round(l.qty * l.rate_cents)) || '</td></tr>',
                    '' order by l.sort)
    into rows_t, rows_h
    from invoice_line l
   where l.invoice_id = i.id and not l.shipping;

  select string_agg(rpad(s.label, 21) || s.val, E'\n' order by s.n),
         string_agg('<tr><td>&nbsp;</td>'
                      || '<td align="right" style="' || sum_l || case when s.strong then sum_s else '' end || '">' || s.label || '</td>'
                      || '<td align="right" style="' || sum_v || case when s.strong then sum_s || ';font-size:18px' else '' end || '">' || s.val || '</td></tr>',
                    '' order by s.n)
    into sums_t, sums_h
    from (values (1, 'Subtotal',  amount_text(i.subtotal_cents), false, true),
                 (2, 'GST total', amount_text(i.gst_cents),      false, true),
                 (3, 'Shipping',  amount_text(i.shipping_cents), false, i.shipping_cents <> 0),
                 (4, 'Total',     amount_text(i.total_cents),    false, true),
                 (5, 'Paid',      '-' || amount_text(least(i.paid_cents, i.total_cents)), false, i.paid_cents > 0),
                 (6, 'Total due', 'A' || money_text(i.due_cents), true, i.stage <> 'deposit'),
                 -- (89) at the deposit stage: what is asked for now, and what is to come
                 (7, 'Deposit due now',     'A' || money_text(i.due_now_cents),   true,  i.stage = 'deposit' and i.due_now_cents > 0),
                 (8, 'Balance owing later', 'A' || money_text(i.due_later_cents), i.due_now_cents = 0, i.stage = 'deposit')
         ) as s(n, label, val, strong, shown)
   where s.shown;

  t := v_msg || E'\n\n'
    || '----------------------------------------' || E'\n'
    || 'TAX INVOICE ' || i.invoice_no || E'\n'
    || 'Date: ' || to_char(i.issued_on, 'DD/MM/YYYY') || E'\n'
    || coalesce('Due: ' || to_char(i.due_on, 'DD/MM/YYYY') || E'\n', '')
    || 'Order: ' || i.order_ref || E'\n\n'
    || 'Invoice to:' || E'\n' || i.bill_to || E'\n\n'
    || coalesce('Ship to:' || E'\n' || nullif(i.ship_to, '') || E'\n\n', '')
    || coalesce(nullif(concat_ws(E'\n', 'Ship date: ' || to_char(i.ship_on, 'DD/MM/YYYY'),
                                        'Ship via: ' || nullif(i.ship_via, ''),
                                        'Tracking no.: ' || nullif(i.tracking, '')), '') || E'\n\n', '')
    || coalesce(rows_t || E'\n\n', '')
    || sums_t || E'\n\n'
    || coalesce(v_notes || E'\n\n', '')
    || coalesce('Payment details' || E'\n' || nullif(b.payment_details, '') || E'\n\n', '')
    || coalesce(nullif(i.note, '') || E'\n\n', '')
    || '----------------------------------------' || E'\n'
    || mail_sign(i.farm_id, true);

  -- The same invoice as the text above, in the farm's card (mail_card):
  -- the message, when it is dated and what order it is for, who it is
  -- to, the lines and the totals, how to pay as a panel, and whose
  -- invoice it is with the street address and the ABN.
  v_owed := case when i.stage = 'deposit' and i.due_now_cents > 0
                 then 'Deposit of A' || money_text(i.due_now_cents) || ' due' || coalesce(' by ' || day_text(i.due_on), '')
                 when i.stage = 'deposit' then 'Deposit received'
                 when i.due_cents > 0
                 then 'A' || money_text(i.due_cents) || ' due' || coalesce(' by ' || day_text(i.due_on), '')
                 when i.paid_cents > 0 then 'Paid in full' end;

  body := para_html(v_msg)
    || '<table role="presentation" ' || tbl || ';margin:8px 0 0;border-bottom:1px solid #dfe4dc;font-size:16px">'
    || coalesce((select string_agg('<tr><td style="padding:9px 12px 9px 0;border-top:1px solid #dfe4dc;color:#5b665f">' || x.label || '</td>'
                                   || '<td align="right" style="padding:9px 0;border-top:1px solid #dfe4dc;white-space:nowrap;'
                                   || 'font-weight:bold;color:#16211b">' || html_esc(x.val) || '</td></tr>', '' order by x.n)
                   from (values (1, 'Date',  to_char(i.issued_on, 'DD/MM/YYYY')),
                                (2, 'Due',   to_char(i.due_on, 'DD/MM/YYYY')),
                                (3, 'Order', i.order_ref)) as x(n, label, val)
                  where x.val is not null), '')
    || '</table>'
    || '<table role="presentation" ' || tbl || ';margin:18px 0 0;font-size:15px"><tr>'
    || '<td valign="top" style="padding:0 12px 0 0' || case when nullif(i.ship_to, '') is not null then ';width:50%' else '' end || '">'
    || '<span style="' || lab || '">Invoice to</span><br>' || replace(html_esc(coalesce(i.bill_to, '')), E'\n', '<br>') || '</td>'
    || coalesce('<td valign="top" style="width:50%"><span style="' || lab || '">Ship to</span><br>'
                || replace(html_esc(nullif(i.ship_to, '')), E'\n', '<br>') || '</td>', '')
    || '</tr></table>'
    || coalesce('<p style="margin:14px 0 0;font-size:14px;color:#5b665f">'
                || html_esc(nullif(concat_ws(' · ', 'Ship date ' || to_char(i.ship_on, 'DD/MM/YYYY'),
                                                     'Ship via ' || nullif(i.ship_via, ''),
                                                     'Tracking no. ' || nullif(i.tracking, '')), ''))
                || '</p>', '')
    || '<table ' || tbl || ';margin:20px 0 0;font-size:15px">'
    || '<tr><th align="left" style="' || th0 || '">Description</th><th align="right" style="' || th || '">Qty</th>'
    || '<th align="right" style="' || th || '">Rate</th>'
    || '<th align="right" style="' || th || '">Amount</th></tr>'
    || coalesce(rows_h, '') || '</table>'
    || '<table role="presentation" ' || tbl || ';margin:8px 0 0;font-size:15px">' || sums_h || '</table>'
    || coalesce('<p style="margin:12px 0 0;font-size:14px;line-height:1.5;color:#5b665f;text-align:right">'
                || replace(html_esc(v_notes), E'\n', '<br>') || '</p>', '')
    || coalesce(box || '<b style="color:#16211b">Payment details</b><br>'
                    || replace(html_esc(nullif(b.payment_details, '')), E'\n', '<br>') || box_end, '')
    || coalesce('<div style="margin:18px 0 0">' || nullif(para_html(nullif(i.note, '')), '') || '</div>', '')
    || '<p style="margin:22px 0 14px;font-size:13px;line-height:1.5;color:#5b665f"><b style="color:#16211b">'
    || coalesce(html_esc(f.name), '') || '</b>'
    || coalesce(' &nbsp;&middot;&nbsp; ABN ' || html_esc(nullif(btrim(b.abn), '')), '')
    || coalesce('<br>' || html_esc(nullif(btrim(f.address), '')), '') || '</p>';

  hh := mail_card(i.farm_id,
                  coalesce(v_owed || '. ', '') || 'Order ' || i.order_ref || '.',
                  'Tax Invoice ' || i.invoice_no,
                  case when i.stage = 'deposit' and i.due_now_cents > 0
                       then 'Please pay the deposit of <b>A' || money_text(i.due_now_cents) || '</b>' || coalesce(' by ' || day_text(i.due_on), '')
                       when i.stage = 'deposit' then 'Deposit received, with thanks.'
                       when i.due_cents > 0
                       then 'Please pay <b>A' || money_text(i.due_cents) || '</b>' || coalesce(' by ' || day_text(i.due_on), '')
                       when i.paid_cents > 0 then 'Paid in full, with thanks.' end,
                  body);

  return mail_put(i.farm_id, 'invoice', i.order_id, i.id,
                  coalesce(nullif(btrim(p_to), ''), i.customer_email), i.customer_name, null,
                  coalesce(nullif(btrim(p_subject), ''), 'Invoice ' || i.invoice_no || ' from ' || f.name),
                  t, hh);
end $$;

notify pgrst, 'reload schema';
