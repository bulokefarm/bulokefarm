-- ============================================================
-- 95. Which deliveries are interstate, for the butcher's summary.
--
-- A harvest has two days deliveries start from: delivery_on, and
-- interstate_on for a place on the carrier's National schedule. The
-- butcher's summary printed those two as "Local delivery" and
-- "Interstate", as if they were the days the cartons go. They are
-- not: an order's day is the carrier's first run on or after them
-- (88), and that is the day the order, its confirmation and the
-- delivery list all show. A harvest whose deliveries start on a
-- Saturday had "Local delivery, Saturday" on its summary and
-- "expected Monday" on every order.
--
-- butcher_delivery() now says of each delivery whether it is
-- interstate, by the test expected_delivery_on() uses: the suburb's
-- own rows of the schedule where it names the suburb, else the
-- postcode's, and National if any of them is. Null for a place the
-- schedule does not have.
--
-- The page (public/butcher.html) lists the days of the local
-- deliveries and of the interstate ones from that, and shows the
-- harvest's two dates, as "from", only where no delivery has a day.
--
-- Nothing else in the function has changed.
-- ============================================================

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
                       order by z.carrier limit 1) as zone,
                     -- (95) On the carrier's National schedule, by the test
                     -- expected_delivery_on() uses: the suburb's own rows where
                     -- the schedule names it, else the postcode's.
                     (select bool_or(z.region = 'National')
                        from delivery_zone z
                       where z.farm_id = fid
                         and z.postcode = btrim(coalesce(v.to_postcode, ''))
                         and (lower(z.suburb) = lower(btrim(coalesce(v.to_suburb, '')))
                              or not exists (select 1 from delivery_zone s
                                              where s.farm_id = fid and s.postcode = z.postcode
                                                and lower(s.suburb) = lower(btrim(coalesce(v.to_suburb, '')))))) as interstate
                from v_order v
               where v.farm_id = fid and v.harvest_id = h.id
                 and v.fulfilment = 'delivery' and v.status <> 'cancelled') d), '[]'::jsonb),
    'files', files);
end $$;

notify pgrst, 'reload schema';
