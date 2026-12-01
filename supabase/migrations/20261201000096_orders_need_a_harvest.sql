-- ============================================================
-- 96. A website order needs a harvest to go on. Where there is
--     none, the website takes an email address instead.
--
-- place_order() took any order. A pack with no open harvest of its
-- kind, or whose harvest was full, was written anyway and waited under
-- "No harvest" for a person to place (72, 77). So with no beef harvest
-- in the book at all the website still took beef orders, and a lamb
-- harvest marked "Fully booked" still took lamb.
--
-- Now a pack that is cut from a harvest can be ordered only while a
-- harvest of its kind is open and has room for it:
--
--   open   status 'open', and still among the harvests the website
--          shows (shop_front: its pick-up day, or its harvest day, no
--          more than a week gone). An open harvest nobody closed is
--          not somewhere to put an order.
--   room   as 77: the boxes the order needs are left on it, or its
--          balance is not known yet.
--
-- Each kind in the order is asked separately, so beef and lamb together
-- need a harvest each. Such an order still goes on neither (an order
-- has one harvest) and is left for a person to place, as before.
-- Anything not cut from a harvest (pies) is ordered as it always was.
--
-- place_order() refuses in words a customer can be shown, and the
-- website does not offer what would be refused (site/site.js): the
-- packs and their prices stay on the page, without the button.
--
-- In the button's place the website asks for an email address.
-- register_interest() is the one new thing a stranger may call. It
-- puts the address on the mailing list (73), which is where "tell me
-- when there is meat to order" has always lived, and notes which kind
-- was asked about and when (subscriber.interest, interest_on). The
-- farm tells them the way it tells everyone: an email to the list when
-- a harvest opens (83).
--
--   - Someone new is added: subscribed, source 'Website'.
--   - Someone already subscribed gains the interest and is otherwise
--     left exactly as they are.
--   - Someone who left the list, or bounced, is subscribed again. The
--     later change wins (73), and typing your address into a form that
--     says "email me" is a later yes. The note says where it came from.
--   - It answers the same whoever asks, and never says whether an
--     address was already known.
--   - Thirty addresses an hour and a hundred and fifty a day, then it
--     asks people to write instead. A hidden field catches scripts, as
--     on the order form.
--   - Nothing is emailed, to them or to the farm: it is a row in the
--     list, seen in Sales -> Mailing list.
--
-- v_subscriber gains interest and interest_on, at the end. 73 builds
-- that view and now steps aside once they are there (README, "Rules
-- learned the hard way").
--
-- place_order() is replaced whole: as 88, with the harvests asked for
-- before anything is written.
--
-- Safe to run more than once.
-- ============================================================

-- ------------------------------------------------------------
-- What someone asked to be told about
-- ------------------------------------------------------------

alter table subscriber
  add column if not exists interest    text[] not null default '{}',
  add column if not exists interest_on timestamptz;

comment on column subscriber.interest is
  'The kinds (beef, lamb) this person asked on the website to be told about, while they could not be ordered (96).';
comment on column subscriber.interest_on is
  'When they last asked. Null for someone who never asked on the website (96).';

create index if not exists subscriber_interest_idx on subscriber (farm_id, interest_on)
  where interest_on is not null;

-- As 73, and the two columns, at the end.
create or replace view v_subscriber with (security_invoker = on) as
select s.id, s.farm_id, s.email, s.first_name, s.last_name, s.state, s.status, s.status_on,
       s.status_note, s.opted_in_on, s.source, s.created_at,
       c.id                     as customer_id,
       c.name                   as customer_name,
       coalesce(c.orders, 0)    as orders,
       s.interest,
       s.interest_on
  from subscriber s
  left join lateral (
    select vc.id, vc.name, vc.orders
      from v_customer vc
     where vc.farm_id = s.farm_id and lower(vc.email) = lower(s.email)
     order by vc.orders desc, vc.created_at
     limit 1) c on true;

grant select on v_subscriber to authenticated;

-- ------------------------------------------------------------
-- "Tell me when": the website's form, for a kind that cannot be
-- ordered today.
--
-- p is {email, kinds: ["beef"], website}. kinds is what they were
-- looking at; a kind this farm does not cut from a harvest is dropped,
-- and none at all is still a yes to the list.
-- ------------------------------------------------------------

create or replace function register_interest(p_farm text, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  fid     uuid;
  s       subscriber;
  known   boolean;
  v_email text := lower(btrim(coalesce(p ->> 'email', '')));
  v_kinds text[];
  v_all   text[];
begin
  select id into fid from farm where slug = p_farm;
  if fid is null then
    raise exception 'Unknown shop';
  end if;

  -- The trap. Looks like success; writes nothing.
  if coalesce(p ->> 'website', '') <> '' then
    return jsonb_build_object('ok', true);
  end if;

  if length(v_email) > 200 or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'That email address does not look right';
  end if;

  select coalesce(array_agg(distinct k.kind order by k.kind), '{}')
    into v_kinds
    from (select lower(btrim(x)) as kind
            from jsonb_array_elements_text(case when jsonb_typeof(p -> 'kinds') = 'array'
                                                then p -> 'kinds' else '[]'::jsonb end) as t(x)) k
   where exists (select 1 from product pr
                  where pr.farm_id = fid and pr.active and pr.from_harvest and pr.kind = k.kind);

  -- One at a time for a farm: the count below is then exact, and the
  -- same address sent twice in the same instant is added once.
  perform pg_advisory_xact_lock(hashtext('register_interest'), hashtext(fid::text));

  if (select count(*) from subscriber
       where farm_id = fid and interest_on > now() - interval '1 hour') >= 30
     or (select count(*) from subscriber
          where farm_id = fid and interest_on > now() - interval '1 day') >= 150 then
    raise exception 'We could not take that just now. Please email us instead.';
  end if;

  select * into s from subscriber where farm_id = fid and lower(email) = v_email;
  known := found;

  if not known then
    insert into subscriber (farm_id, email, status, status_on, opted_in_on, source,
                            interest, interest_on, recorded_by)
    values (fid, v_email, 'subscribed', now(), now(), 'Website', v_kinds, now(), null);
  else
    -- Every kind they have asked about, this time and before.
    select coalesce(array_agg(distinct k order by k), '{}') into v_all
      from unnest(s.interest || v_kinds) as k;
    if s.status <> 'subscribed' then
      update subscriber
         set status = 'subscribed', status_on = now(), opted_in_on = now(),
             status_note = 'Asked on the website to be told when we are taking orders',
             interest = v_all, interest_on = now()
       where id = s.id;
    elsif v_all <> s.interest or s.interest_on is null or s.interest_on < now() - interval '1 day' then
      -- Asking again the same day changes nothing, so it writes nothing.
      update subscriber set interest = v_all, interest_on = now() where id = s.id;
    end if;
  end if;

  return jsonb_build_object('ok', true);
end $$;

revoke execute on function register_interest(text, jsonb) from public;
grant  execute on function register_interest(text, jsonb) to anon, authenticated;

-- ------------------------------------------------------------
-- place_order(): as 88; a pack cut from a harvest needs an open
-- harvest of its kind with room for it, or the order is refused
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
         coalesce(sum(w.qty * pr.deposit_cents), 0)
    into n, n_ok, dep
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

notify pgrst, 'reload schema';
