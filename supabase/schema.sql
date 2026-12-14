--
-- PostgreSQL database dump
--

\restrict l3bgJGrDUd8HXv1SBytoJb0TdxwiwlAU0d3uAcfouoeBobSxONBFpuKZ7rClflx

-- Dumped from database version 17.6
-- Dumped by pg_dump version 17.12 (Ubuntu 17.12-1.pgdg26.04+1)

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: public; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA public;


--
-- Name: SCHEMA public; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON SCHEMA public IS 'standard public schema';


--
-- Name: animal_class_t; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.animal_class_t AS ENUM (
    'calf',
    'weaner',
    'yearling',
    'harvest',
    'breeder',
    'protector',
    'bull',
    'lamb',
    'ram'
);


--
-- Name: consign_dir_t; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.consign_dir_t AS ENUM (
    'out',
    'in'
);


--
-- Name: cryo_kind_t; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.cryo_kind_t AS ENUM (
    'received',
    'used',
    'discarded',
    'sent_out',
    'returned',
    'stocktake'
);


--
-- Name: cycle_t; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.cycle_t AS ENUM (
    'autumn',
    'spring'
);


--
-- Name: destination_t; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.destination_t AS ENUM (
    'saleyard',
    'abattoir',
    'property',
    'agent',
    'other'
);


--
-- Name: farm_role_t; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.farm_role_t AS ENUM (
    'owner',
    'manager',
    'viewer',
    'butcher'
);


--
-- Name: joining_method_t; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.joining_method_t AS ENUM (
    'natural',
    'ai'
);


--
-- Name: joining_outcome_t; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.joining_outcome_t AS ENUM (
    'unknown',
    'in_calf',
    'empty',
    'calved',
    'aborted',
    'lost',
    'closed'
);


--
-- Name: life_state_t; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.life_state_t AS ENUM (
    'alive',
    'sold',
    'died',
    'slaughtered'
);


--
-- Name: nvd_kind_t; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.nvd_kind_t AS ENUM (
    'book',
    'envd'
);


--
-- Name: origin_t; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.origin_t AS ENUM (
    'bred',
    'purchased',
    'reference'
);


--
-- Name: paddock_change_t; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.paddock_change_t AS ENUM (
    'split',
    'merge',
    'reshape',
    'rename'
);


--
-- Name: sex_t; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.sex_t AS ENUM (
    'female',
    'male',
    'steer',
    'unknown',
    'wether'
);


--
-- Name: shearing_kind_t; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.shearing_kind_t AS ENUM (
    'shearing',
    'crutching',
    'clip',
    'marking'
);


--
-- Name: species_t; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.species_t AS ENUM (
    'cattle',
    'sheep'
);


--
-- Name: add_member(text, public.farm_role_t); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.add_member(p_email text, p_role public.farm_role_t DEFAULT 'viewer'::public.farm_role_t) RETURNS text
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  uid   uuid;
  fid   uuid := current_farm();
  who   text;
begin
  if fid is null or my_role() <> 'owner' then
    raise exception 'Only an owner can add people to the farm';
  end if;
  select u.id into uid from auth.users u
   where lower(u.email) = lower(trim(p_email));
  if uid is null then
    raise exception 'There is no login for % yet. One has to be created for them first; then add them here.', trim(p_email);
  end if;
  insert into farm_member (farm_id, user_id, role, active)
  values (fid, uid, p_role, true)
  on conflict (farm_id, user_id) do update set role = excluded.role, active = true;
  update farm_user set current_farm_id = coalesce(current_farm_id, fid) where id = uid;
  select display_name into who from farm_user where id = uid;
  return who;
end $$;


--
-- Name: amount_text(numeric); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.amount_text(p_cents numeric) RETURNS text
    LANGUAGE sql STABLE STRICT
    SET search_path TO 'public'
    AS $$
  select case when p_cents < 0 then '-' else '' end || btrim(to_char(abs(p_cents) / 100.0, '999,999,990.00'))
$$;


--
-- Name: animal_code_parts(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.animal_code_parts() RETURNS trigger
    LANGUAGE plpgsql
    AS $_$
declare m text[];
begin
  m := regexp_match(coalesce(new.stock_code, ''), '^\s*([A-Za-z]{1,2})\s*(\d{1,6})\s*$');
  if m is not null then
    new.year_letter := upper(m[1]);
    new.herd_number := m[2]::int;
  end if;
  return new;
end $_$;


--
-- Name: FUNCTION animal_code_parts(); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.animal_code_parts() IS 'Splits a typed stock code into year_letter (one or two letters) and herd_number (up to six digits). Anything else is kept as written.';


--
-- Name: answers_for(jsonb, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.answers_for(p_questions jsonb, p_given jsonb) RETURNS jsonb
    LANGUAGE sql IMMUTABLE
    SET search_path TO 'public'
    AS $$
  select jsonb_object_agg(
           q ->> 'label',
           coalesce((select g.value
                       from jsonb_each_text(case when jsonb_typeof(p_given) = 'object' then p_given else '{}'::jsonb end) g
                      where g.key = q ->> 'label' and (q -> 'choices') ? g.value),
                    q -> 'choices' ->> 0))
    from jsonb_array_elements(case when jsonb_typeof(p_questions) = 'array' then p_questions else '[]'::jsonb end) q
   where coalesce(q ->> 'label', '') <> ''
     and jsonb_typeof(q -> 'choices') = 'array' and jsonb_array_length(q -> 'choices') > 0
$$;


--
-- Name: beat(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.beat() RETURNS timestamp with time zone
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  update heartbeat set beat_at = now() where ok returning beat_at;
$$;


--
-- Name: blank_to_null(jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.blank_to_null(p jsonb) RETURNS jsonb
    LANGUAGE sql IMMUTABLE
    SET search_path TO 'public'
    AS $$
  select coalesce(jsonb_object_agg(k, case when v = '""'::jsonb then 'null'::jsonb else v end), '{}'::jsonb)
    from jsonb_each(p) as e(k, v)
$$;


--
-- Name: butcher_delivery(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.butcher_delivery(p_harvest uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: FUNCTION butcher_delivery(p_harvest uuid); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.butcher_delivery(p_harvest uuid) IS 'A harvest''s deliveries, where and when the carrier collects, and its label files: what the manifest is made from. The butcher gets it for a released harvest only.';


--
-- Name: butcher_harvests(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.butcher_harvests() RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  fid  uuid := current_farm();
  role text := my_role()::text;
begin
  if fid is null or role is null then
    raise exception 'Sign in first';
  end if;
  return coalesce((
    select jsonb_agg(to_jsonb(x) order by x.harvest_on desc)
      from (select h.id, h.code, h.kind, h.title, h.harvest_on, h.butcher_on, h.pickup_on,
                   h.butcher_released_at is not null as released,
                   (select coalesce(sum(l.qty), 0)
                      from order_line l
                      join customer_order o on o.id = l.order_id
                     where o.harvest_id = h.id and o.status <> 'cancelled' and l.for_butcher) as packs
              from harvest h
             where h.farm_id = fid
               and (role <> 'butcher' or h.butcher_released_at is not null)) x), '[]'::jsonb);
end $$;


--
-- Name: butcher_pack(uuid, boolean, numeric); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.butcher_pack(p_line uuid, p_packed boolean, p_actual_kg numeric DEFAULT NULL::numeric) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  fid  uuid := current_farm();
  role text := my_role()::text;
begin
  if fid is null or role is null or role not in ('butcher', 'owner', 'manager') then
    raise exception 'Not allowed';
  end if;
  update order_line l
     set packed    = p_packed,
         actual_kg = case when p_actual_kg is null then l.actual_kg
                          when p_actual_kg = 0     then null
                          else p_actual_kg end
   where l.id = p_line and l.farm_id = fid
     and exists (select 1 from customer_order o
                   join harvest h on h.id = o.harvest_id
                  where o.id = l.order_id
                    and (role <> 'butcher' or h.butcher_released_at is not null));
  if not found then
    raise exception 'No such pack';
  end if;
end $$;


--
-- Name: butcher_sheet(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.butcher_sheet(p_harvest uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  fid  uuid := current_farm();
  role text := my_role()::text;
  h    harvest;
begin
  if fid is null or role is null then
    raise exception 'Sign in first';
  end if;
  select * into h from harvest where id = p_harvest and farm_id = fid;
  if not found or (role = 'butcher' and h.butcher_released_at is null) then
    raise exception 'That harvest is not available';
  end if;

  return jsonb_build_object(
    'role', role,
    'farm', (select jsonb_build_object('name', f.name, 'logo_url', f.logo_url,
                                       'phone', b.phone, 'email', b.email)
               from farm f left join farm_business b on b.farm_id = f.id
              where f.id = fid),
    'harvest', jsonb_build_object(
      'id', h.id, 'code', h.code, 'kind', h.kind, 'title', h.title,
      'harvest_on', h.harvest_on, 'butcher_on', h.butcher_on, 'pickup_on', h.pickup_on,
      'delivery_on', h.delivery_on, 'interstate_on', h.interstate_on,
      'interstate_note', h.interstate_note, 'butcher_name', h.butcher_name,
      'pickup_place', h.pickup_place, 'head', h.head, 'carcass_kg', h.carcass_kg,
      'butcher_note', h.butcher_note, 'released', h.butcher_released_at is not null),
    'boxes', coalesce((
      select jsonb_agg(to_jsonb(b) order by b.box_no)
        from (
          select row_number() over (order by o.order_no, l.sort, l.created_at, g.n, k.c) as box_no,
                 row_number() over (partition by o.id order by l.sort, l.created_at, g.n, k.c) as idx,
                 count(*)     over (partition by o.id)                              as of,
                 l.id                                    as line_id,
                 order_ref(fb.order_prefix, o.order_no)  as order_ref,
                 c.name                                  as customer,
                 o.fulfilment,
                 l.description                           as pack,
                 g.n                                     as pack_no,     -- which of the line's packs
                 k.c                                     as carton,      -- which of that pack's boxes
                 x.cartons,                                              -- how many boxes that pack fills
                 round(l.size_kg / x.cartons, 2)         as size_kg,     -- in this box
                 l.qty                                   as line_qty,
                 l.packed,
                 l.actual_kg,
                 l.butcher_note,
                 l.answers,
                 x.sheet                                 as cut_sheet,
                 sheet_marks_on(x.sheet, l.sheet_marks)  as marks,       -- what is changed on it for this order (82)
                 l.butcher_comment,
                 l.butcher_comment_at                    as comment_at,
                 (select case when fm.role::text = 'butcher' then 'butcher' else 'farm' end
                    from farm_member fm
                   where fm.user_id = l.butcher_comment_by and fm.farm_id = l.farm_id) as comment_by,
                 case when x.own_sheet then 1
                      else round(coalesce(po.sheet_multiple, 1) / x.cartons, 2) end as sheet_multiple,
                 (x.own_sheet and x.cartons > 1)         as split_boxes,
                 coalesce(nullif(o.ship_name, ''),  case when d.theirs then nullif(c.delivery_name, '')  end, c.name)  as to_name,
                 coalesce(nullif(o.ship_phone, ''), case when d.theirs then nullif(c.delivery_phone, '') end, c.phone) as to_phone,
                 case when o.fulfilment = 'delivery' then
                   jsonb_build_object(
                     'street',   case when coalesce(o.ship_street, '') <> '' then o.ship_street   when d.theirs then c.delivery_street   else c.street   end,
                     'suburb',   case when coalesce(o.ship_street, '') <> '' then o.ship_suburb   when d.theirs then c.delivery_suburb   else c.suburb   end,
                     'state',    case when coalesce(o.ship_street, '') <> '' then o.ship_state    when d.theirs then c.delivery_state    else c.state    end,
                     'postcode', case when coalesce(o.ship_street, '') <> '' then o.ship_postcode when d.theirs then c.delivery_postcode else c.postcode end,
                     'instructions', o.ship_instructions,
                     'deliver_on', o.deliver_on,
                     'carrier_ref', o.carrier_ref)
                 end                                     as ship
            from customer_order o
            join customer c    on c.id = o.customer_id
            -- (87) the same rule as v_order: nothing typed on a delivery, and the
            -- customer has a delivery address
            cross join lateral (select o.fulfilment = 'delivery' and coalesce(o.ship_street, '') = ''
                                       and coalesce(c.delivery_street, '') <> '' as theirs) d
            join order_line l  on l.order_id = o.id and l.for_butcher
            left join product_option po on po.id = l.product_option_id
            left join product pr        on pr.id = po.product_id
            left join farm_business fb  on fb.farm_id = o.farm_id
            cross join lateral (select greatest(l.cartons, 1) as cartons,
                                       (l.cut_sheet is not null or po.cut_sheet is not null) as own_sheet,
                                       coalesce(l.cut_sheet, po.cut_sheet, pr.cut_sheet) as sheet) x
            cross join lateral generate_series(1, l.qty)     as g(n)
            cross join lateral generate_series(1, x.cartons) as k(c)
           where o.harvest_id = h.id and o.status <> 'cancelled') b), '[]'::jsonb),
    -- What there is to sell, what is on these sheets, and the difference (77).
    'balance', (select jsonb_build_object('boxes', b.boxes, 'sold', b.boxes_sold, 'left', b.boxes_left,
                                          'head', b.head, 'per_head', b.per_head, 'box_kg', b.box_kg)
                  from v_harvest_balance b where b.id = h.id),
    'remaining_sheet', h.remaining_sheet);
end $$;


--
-- Name: butcher_sheet_change(uuid, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.butcher_sheet_change(p_line uuid, p_change jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
declare
  fid       uuid := current_farm();
  role      text := my_role()::text;
  farm_side boolean;
  l         order_line;
  sheet     jsonb;
  cols      text[];
  marks     jsonb;
  stamp     jsonb;
  part      text;
  c         jsonb;
  ri        int;
  k         text;      -- the key the line's changes are filed under
  nm        text;      -- the line's name, as the sheet has it
  m         jsonb;
  col       text;
  ci        int;
  txt       text;
  was       text;
begin
  if fid is null or role is null or role not in ('butcher', 'owner', 'manager') then
    raise exception 'Not allowed';
  end if;
  farm_side := role <> 'butcher';
  if jsonb_typeof(p_change) is distinct from 'object' then
    raise exception 'Nothing to change';
  end if;

  -- The pack: on this farm, on a harvest, on an order that still stands;
  -- and for a butcher, on a harvest released to them.
  select ol.* into l
    from order_line ol
    join customer_order o on o.id = ol.order_id
    join harvest h        on h.id = o.harvest_id
   where ol.id = p_line and ol.farm_id = fid and ol.for_butcher and o.status <> 'cancelled'
     and (farm_side or h.butcher_released_at is not null)
     for update of ol;
  if not found then
    raise exception 'No such pack';
  end if;

  select coalesce(l.cut_sheet, po.cut_sheet, pr.cut_sheet) into sheet
    from (select 1) one
    left join product_option po on po.id = l.product_option_id
    left join product pr        on pr.id = po.product_id;
  cols  := array(select jsonb_array_elements_text(
             case when jsonb_typeof(sheet -> 'columns') = 'array' then sheet -> 'columns' else '[]'::jsonb end));
  marks := case when jsonb_typeof(l.sheet_marks) = 'object' then l.sheet_marks else '{}'::jsonb end;
  stamp := jsonb_build_object('by', case when farm_side then 'farm' else 'butcher' end, 'at', now());

  if (p_change ? 'strikes' or p_change ? 'note' or coalesce(p_change -> 'drop_lost', 'false'::jsonb) = 'true'::jsonb)
     and not farm_side then
    raise exception 'Only the farm can mark a line as not required or change its note';
  end if;

  -- Clearing what the sheet no longer has comes first, so that a change
  -- made in the same save is not mistaken for one of them.
  if coalesce(p_change -> 'drop_lost', 'false'::jsonb) = 'true'::jsonb then
    select coalesce(jsonb_object_agg(e.key, x.v) filter (where x.v ? 'off' or x.v -> 'set' <> '{}'::jsonb), '{}'::jsonb)
      into marks
      from jsonb_each(marks) e
      join sheet_row_keys(sheet) rk on rk.key = e.key
     cross join lateral (
       select e.value || jsonb_build_object('set', coalesce((
                select jsonb_object_agg(s.key, s.value)
                  from jsonb_each(case when jsonb_typeof(e.value -> 'set') = 'object'
                                       then e.value -> 'set' else '{}'::jsonb end) s
                 where s.key = any (cols)), '{}'::jsonb)) as v) x;
  end if;

  foreach part in array array['strikes', 'cells'] loop
    continue when not p_change ? part;
    if jsonb_typeof(p_change -> part) <> 'array' or jsonb_array_length(p_change -> part) > 200 then
      raise exception 'Nothing to change';
    end if;
    for c in select * from jsonb_array_elements(p_change -> part) loop
      if jsonb_typeof(c -> 'i') is distinct from 'number' or (c ->> 'i') !~ '^[0-9]{1,4}$' then
        raise exception 'Nothing to change';
      end if;
      ri := (c ->> 'i')::int;
      k := null;
      select rk.key, rk.name into k, nm from sheet_row_keys(sheet) rk where rk.i = ri;
      if k is null or coalesce(nm, '') <> coalesce(c ->> 'row', '') then
        raise exception 'This sheet has been changed since the page was opened. Reload the page and make the change again.';
      end if;
      m := coalesce(marks -> k, '{}'::jsonb);

      if part = 'strikes' then
        if coalesce(c -> 'off', 'false'::jsonb) = 'true'::jsonb then
          txt := nullif(btrim(regexp_replace(coalesce(c ->> 'why', ''), '\s+', ' ', 'g')), '');
          if length(txt) > 200 then
            raise exception 'That reason is too long: 200 characters at most';
          end if;
          m := (m - 'why') || jsonb_build_object('row', nm, 'off', true)
               || case when txt is null then '{}'::jsonb else jsonb_build_object('why', txt) end || stamp;
        else
          m := (m - 'off' - 'why') || stamp;
        end if;
      else
        col := c ->> 'column';
        ci  := array_position(cols, col);
        if ci is null or ci = 1 then
          raise exception 'That part of the sheet cannot be changed here';
        end if;
        txt := btrim(regexp_replace(coalesce(c ->> 'text', ''), '\s+', ' ', 'g'));
        if length(txt) > 300 then
          raise exception 'That instruction is too long: 300 characters at most';
        end if;
        was := btrim(regexp_replace(coalesce(sheet -> 'rows' -> ri ->> (ci - 1), ''), '\s+', ' ', 'g'));
        if txt = was then
          m := m #- array['set', col];                    -- back to standard
        else
          m := m || jsonb_build_object('row', nm,
                      'set', coalesce(m -> 'set', '{}'::jsonb) || jsonb_build_object(col, txt)) || stamp;
        end if;
      end if;

      -- Nothing left that differs from the sheet: the line is forgotten.
      if m ? 'off' or coalesce(m -> 'set', '{}'::jsonb) <> '{}'::jsonb then
        marks := marks || jsonb_build_object(k, m);
      else
        marks := marks - k;
      end if;
    end loop;
  end loop;

  if p_change ? 'comment' then
    txt := nullif(btrim(coalesce(p_change ->> 'comment', '')), '');
    if length(txt) > 2000 then
      raise exception 'That comment is too long: 2,000 characters at most';
    end if;
    if txt is distinct from l.butcher_comment then
      l.butcher_comment    := txt;
      l.butcher_comment_at := case when txt is not null then now() end;
      l.butcher_comment_by := case when txt is not null then auth.uid() end;
    end if;
  end if;

  if p_change ? 'note' then
    txt := nullif(btrim(coalesce(p_change ->> 'note', '')), '');
    if length(txt) > 2000 then
      raise exception 'That note is too long: 2,000 characters at most';
    end if;
    l.butcher_note := txt;
  end if;

  update order_line
     set sheet_marks        = nullif(marks, '{}'::jsonb),
         butcher_comment    = l.butcher_comment,
         butcher_comment_at = l.butcher_comment_at,
         butcher_comment_by = l.butcher_comment_by,
         butcher_note       = l.butcher_note
   where id = l.id;

  return jsonb_build_object(
    'marks', sheet_marks_on(sheet, marks),
    'butcher_comment', l.butcher_comment,
    'comment_at', l.butcher_comment_at,
    'comment_by', (select case when fm.role::text = 'butcher' then 'butcher' else 'farm' end
                     from farm_member fm where fm.user_id = l.butcher_comment_by and fm.farm_id = fid),
    'butcher_note', l.butcher_note);
end $_$;


--
-- Name: campaign_part_html(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.campaign_part_html(p text) RETURNS text
    LANGUAGE sql IMMUTABLE
    SET search_path TO 'public'
    AS $$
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


--
-- Name: campaign_part_text(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.campaign_part_text(p text) RETURNS text
    LANGUAGE sql IMMUTABLE
    SET search_path TO 'public'
    AS $$
  select coalesce(string_agg(plain_line(s.x), E'\n\n' order by s.n), '')
    from (select btrim(t.x, E' \n\t') as x, t.n
            from regexp_split_to_table(coalesce(p, ''), E'\n[ \t]*\n+') with ordinality as t(x, n)) s
   where s.x <> ''
$$;


--
-- Name: campaign_preview(jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.campaign_preview(p jsonb) RETURNS text
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: campaign_retry(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.campaign_retry(p_campaign uuid) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: campaign_send(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.campaign_send(p_campaign uuid) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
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
end $_$;


--
-- Name: campaign_test(uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.campaign_test(p_campaign uuid, p_to text DEFAULT NULL::text) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: campaign_unsub_base(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.campaign_unsub_base(p_farm uuid) RETURNS text
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select 'https://' || nullif(btrim(regexp_replace(lower(b.website), '^https?://', ''), ' /'), '') || '/unsubscribe'
    from farm_business b where b.farm_id = p_farm
$$;


--
-- Name: campaign_write(uuid, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.campaign_write(p_farm uuid, p jsonb, OUT t text, OUT h text) RETURNS record
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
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
end $_$;


--
-- Name: can_read(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.can_read() RETURNS boolean
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  select coalesce(my_role()::text in ('owner', 'manager', 'viewer'), false)
$$;


--
-- Name: FUNCTION can_read(); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.can_read() IS 'Owner, manager or viewer on the session''s farm. A butcher is a member but not a reader.';


--
-- Name: can_write(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.can_write() RETURNS boolean
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  select my_role() in ('owner', 'manager')
$$;


--
-- Name: farm_today(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.farm_today() RETURNS date
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  select (current_timestamp at time zone 'Australia/Melbourne')::date
$$;


--
-- Name: FUNCTION farm_today(); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.farm_today() IS 'Today at the farm. Correct regardless of session timezone; prefer over current_date in new views.';


--
-- Name: close_expectations(uuid[], date, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.close_expectations(p_ids uuid[], p_on date DEFAULT public.farm_today(), p_note text DEFAULT NULL::text) RETURNS integer
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare
  n       int;
  orphans text;
  stamp   text;
begin
  if p_ids is null or array_length(p_ids, 1) is null then
    raise exception 'Nothing chosen to close';
  end if;

  select string_agg(coalesce(a.stock_code, a.name, 'an unnamed dam'), ', ' order by a.stock_code)
    into orphans
    from expected_calving e
    join animal a on a.id = e.dam_id
   where e.id = any(p_ids)
     and e.resolved_calving_id is null
     and e.joining_id is null;
  if orphans is not null then
    raise exception 'No joining on file behind the expectation for %. Record the joining, or the calving, and close again.', orphans;
  end if;

  stamp := 'Closed ' || to_char(coalesce(p_on, farm_today()), 'DD Mon YYYY')
        || ': ' || coalesce(nullif(trim(p_note), ''), 'season over, result not recorded per dam');

  update joining j
     set outcome = 'closed',
         notes   = concat_ws(E'\n', nullif(trim(j.notes), ''), stamp)
    from expected_calving e
   where e.id = any(p_ids)
     and e.resolved_calving_id is null
     and e.joining_id = j.id
     and j.outcome not in ('empty','aborted','lost','calved','closed');

  get diagnostics n = row_count;
  return n;
end $$;


--
-- Name: FUNCTION close_expectations(p_ids uuid[], p_on date, p_note text); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.close_expectations(p_ids uuid[], p_on date, p_note text) IS 'Season over for these expectations: the joining behind each is marked closed (result not recorded per dam), with the note, and the expectation comes off Due. Returns how many joinings were closed.';


--
-- Name: close_feed_runs_on_exhaustion(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.close_feed_runs_on_exhaustion() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
begin
  -- Deliberately does nothing. An empty store does not take the
  -- cattle off feed; only feed_run_end() does that. Kept as a no-op
  -- so databases that already ran 034 lose the behaviour on upgrade
  -- rather than keeping a stale definition.
  return null;
end $$;


--
-- Name: consign_animals(uuid, uuid[], boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.consign_animals(p_consignment uuid, p_animal_ids uuid[], p_override_whp boolean DEFAULT false) RETURNS integer
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare
  c        consignment%rowtype;
  blocked  text;
  new_state life_state_t;
  n int;
begin
  select * into c from consignment where id = p_consignment;
  if not found then raise exception 'Consignment not found'; end if;

  if c.direction = 'out' and not p_override_whp then
    select string_agg(stock_code, ', ' order by stock_code) into blocked
      from v_animal_clearance
     where animal_id = any(p_animal_ids) and clear_domestic > c.consigned_on;
    if blocked is not null then
      raise exception 'Still inside a withholding period: %', blocked;
    end if;
  end if;

  insert into consignment_animal (consignment_id, animal_id)
  select p_consignment, unnest(p_animal_ids)
  on conflict do nothing;
  get diagnostics n = row_count;

  if c.direction = 'out' then
    new_state := case when c.destination_kind = 'abattoir'
                      then 'slaughtered'::life_state_t else 'sold'::life_state_t end;

    insert into animal_status (animal_id, effective_on, life_state, class, reason)
    select unnest(p_animal_ids), c.consigned_on, new_state, null,
           concat_ws(' ', 'Consigned to', c.destination,
                     case when c.nvd_serial is not null then '· NVD '||c.nvd_serial end)
    on conflict (animal_id, effective_on) do update
      set life_state = excluded.life_state, reason = excluded.reason;

    update paddock_stay set moved_out = c.consigned_on
     where animal_id = any(p_animal_ids) and moved_out is null;
  end if;

  update consignment set head_declared = (
    select count(*) from consignment_animal where consignment_id = p_consignment)
   where id = p_consignment;

  return n;
end $$;


--
-- Name: cryo_ref_code(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cryo_ref_code(ref text) RETURNS text
    LANGUAGE sql IMMUTABLE
    SET search_path TO 'public'
    AS $_$
  select case when m is null then null else
    upper(m[1]) || ' ' ||
    -- Two digits is the house style: S 05, T 02. Three stay as they
    -- are. lpad would truncate 122 to 12, which is worse than useless.
    case when length(m[2]) >= 2 then m[2] else '0' || m[2] end
  end
  from regexp_match(
         regexp_replace(coalesce(ref, ''),
           '^\s*(SD|Bul|Bu|Buloke|Rup|Rupari|B)\.?\s+', '', 'i'),
         '([A-Za-z]{1,2})\s?0*([0-9]{1,3})\s*$') as m;
$_$;


--
-- Name: FUNCTION cryo_ref_code(ref text); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.cryo_ref_code(ref text) IS 'Pulls the stock code out of a written reference. Breed and herd prefixes are dropped; the trailing letter and number is the tag.';


--
-- Name: current_farm(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.current_farm() RETURNS uuid
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select coalesce(
    (select u.current_farm_id
       from farm_user u
       join farm_member m on m.farm_id = u.current_farm_id
                         and m.user_id = u.id and m.active
      where u.id = auth.uid()),
    (select m.farm_id
       from farm_member m
      where m.user_id = auth.uid() and m.active
      order by m.created_at
      limit 1),
    case when auth.uid() is null
         then nullif(current_setting('app.farm', true), '')::uuid
    end)
$$;


--
-- Name: FUNCTION current_farm(); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.current_farm() IS 'The farm this session works in: membership for a signed-in user, the app.farm setting for a script with no JWT.';


--
-- Name: dam_gestation_moves_plans(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.dam_gestation_moves_plans() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if new.gestation_days is distinct from old.gestation_days then
    update planned_joining set planned_on = planned_on
     where dam_id = new.id and planned_on is not null
       and joining_id is null and cancelled_on is null;
  end if;
  return new;
end $$;


--
-- Name: day_text(date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.day_text(p date) RETURNS text
    LANGUAGE sql STABLE STRICT
    SET search_path TO 'public'
    AS $$
  select to_char(p, 'FMDay FMDD FMMonth YYYY')
$$;


--
-- Name: delivery_lookup(text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.delivery_lookup(p_farm text, p_postcode text) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select jsonb_build_object(
           'postcode', z.postcode, 'zone', string_agg(distinct z.zone, ' / '),
           'region', min(z.region),
           'days', array_remove(array[
             case when bool_or(z.mon) then 'Mon' end, case when bool_or(z.tue) then 'Tue' end,
             case when bool_or(z.wed) then 'Wed' end, case when bool_or(z.thu) then 'Thu' end,
             case when bool_or(z.fri) then 'Fri' end, case when bool_or(z.sat) then 'Sat' end], null))
    from delivery_zone z
    join farm f on f.id = z.farm_id
   where f.slug = p_farm and z.postcode = btrim(p_postcode)
   group by z.postcode
$$;


--
-- Name: delivery_price(uuid, text, text, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.delivery_price(p_farm uuid, p_postcode text, p_suburb text, p_boxes integer) RETURNS jsonb
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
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


--
-- Name: FUNCTION delivery_price(p_farm uuid, p_postcode text, p_suburb text, p_boxes integer); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.delivery_price(p_farm uuid, p_postcode text, p_suburb text, p_boxes integer) IS 'The farm''s price for a delivery of so many boxes to a suburb: cents (GST included), fee_cents (what goes on the order, ex GST), whether it is metro, and the carrier''s zone. Null where the farm has no price for it: no price list, a place off the carrier''s schedule, no boxes (98).';


--
-- Name: delivery_quote(text, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.delivery_quote(p_farm text, p jsonb) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: FUNCTION delivery_quote(p_farm text, p jsonb); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.delivery_quote(p_farm text, p jsonb) IS 'What the farm charges to deliver an order not yet placed: {postcode, suburb, items: [{option_id, qty}]}. Callable with no login; says a price and nothing else (98).';


--
-- Name: expected_delivery_on(uuid, text, text, date, date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.expected_delivery_on(p_farm uuid, p_postcode text, p_suburb text, p_from date, p_interstate_from date) RETURNS date
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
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


--
-- Name: FUNCTION expected_delivery_on(p_farm uuid, p_postcode text, p_suburb text, p_from date, p_interstate_from date); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.expected_delivery_on(p_farm uuid, p_postcode text, p_suburb text, p_from date, p_interstate_from date) IS 'The carrier''s first run to a suburb on or after the day deliveries start (the interstate day for a place on the National schedule). Null for a place the schedule does not have (88).';


--
-- Name: farm_id_from_parent(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.farm_id_from_parent() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $_$   -- invoker: the lookups are under RLS
declare
  i   int := 0;
  ref uuid;
  f   uuid;
  found_farm uuid;
begin
  while i < tg_nargs loop
    ref := (to_jsonb(new) ->> tg_argv[i + 1])::uuid;
    if ref is not null then
      execute format('select farm_id from %I where id = $1', tg_argv[i])
         into f using ref;
      if f is null then
        raise exception 'No % on this farm for %', tg_argv[i], tg_argv[i + 1]
          using errcode = 'foreign_key_violation';
      end if;
      if found_farm is not null and f <> found_farm then
        raise exception '% belongs to another farm', tg_argv[i + 1]
          using errcode = 'foreign_key_violation';
      end if;
      found_farm := f;
    end if;
    i := i + 2;
  end loop;

  new.farm_id := coalesce(found_farm, new.farm_id, current_farm());
  if new.farm_id is null then
    raise exception 'No farm for this %', tg_table_name;
  end if;
  return new;
end $_$;


--
-- Name: fee_ex_gst(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fee_ex_gst(p_inc_cents integer) RETURNS integer
    LANGUAGE sql IMMUTABLE
    SET search_path TO 'public'
    AS $$
  select (case when x.c + round(x.c * 0.10) > p_inc_cents then x.c - 1 else x.c end)::int
    from (select round(p_inc_cents / 1.1) as c) x
$$;


--
-- Name: FUNCTION fee_ex_gst(p_inc_cents integer); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.fee_ex_gst(p_inc_cents integer) IS 'The ex GST fee whose 10% brings it back to a GST-inclusive price; a cent under where no figure does (98).';


--
-- Name: feed_line_changed(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.feed_line_changed() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
begin
  perform feed_source_close_if_empty(
    coalesce(new.feed_source_id, old.feed_source_id));
  return null;
end $$;


--
-- Name: feed_qty_kg(numeric, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.feed_qty_kg(qty numeric, unit text) RETURNS numeric
    LANGUAGE sql IMMUTABLE
    SET search_path TO 'public'
    AS $$
  select case lower(coalesce(unit, ''))
           when 'kg'     then qty
           when 'kgs'    then qty
           when 't'      then qty * 1000
           when 'tonne'  then qty * 1000
           when 'tonnes' then qty * 1000
           when 'ton'    then qty * 1000
           else null
         end
$$;


--
-- Name: feed_resolve_refs(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.feed_resolve_refs() RETURNS integer
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare n integer;
begin
  insert into feed_event_animal (feed_event_id, animal_id)
  select r.feed_event_id, a.id
    from feed_event_ref r
    join animal a
      on a.stock_code = r.stock_code
     and a.origin <> 'reference'
   on conflict do nothing;
  get diagnostics n = row_count;
  return n;
end $$;


--
-- Name: FUNCTION feed_resolve_refs(); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.feed_resolve_refs() IS 'Attaches paper-named animals to their feeding events as they appear in the herd. Run again after any herd import.';


--
-- Name: feed_run_end(uuid, date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.feed_run_end(p_source uuid, p_on date DEFAULT CURRENT_DATE) RETURNS integer
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare n integer;
begin
  update feed_event
     set ended_on = greatest(p_on, fed_on)
   where feed_source_id = p_source
     and ended_on is null;
  get diagnostics n = row_count;
  return n;
end $$;


--
-- Name: FUNCTION feed_run_end(p_source uuid, p_on date); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.feed_run_end(p_source uuid, p_on date) IS 'Takes the mob off a feed run on the given day. Called when the feeder is seen empty — never inferred.';


--
-- Name: feed_source_close_if_empty(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.feed_source_close_if_empty(sid uuid) RETURNS void
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare
  qty_in numeric;
  used   numeric;
  adj    numeric;
  asof   date;
begin
  if sid is null then return; end if;

  select quantity into qty_in
    from feed_source where id = sid and exhausted_on is null;
  if qty_in is null then return; end if;

  select coalesce(sum(qty), 0), max(fed_on) into used, asof
    from feed_event where feed_source_id = sid;
  select coalesce(sum(qty_delta), 0) into adj
    from feed_adjustment where feed_source_id = sid;

  if qty_in + adj - used <= 0 then
    update feed_source
       set exhausted_on = coalesce(asof, current_date)
     where id = sid and exhausted_on is null;
  end if;
end $$;


--
-- Name: feed_source_quantity_changed(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.feed_source_quantity_changed() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
begin
  perform feed_source_close_if_empty(new.id);
  return null;
end $$;


--
-- Name: handle_new_user(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.handle_new_user() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  insert into farm_user (id, display_name)
  values (new.id, coalesce(new.raw_user_meta_data->>'name', new.email))
  on conflict (id) do nothing;
  return new;
end $$;


--
-- Name: harvest_file_ok(text, boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.harvest_file_ok(p_name text, p_write boolean) RETURNS boolean
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
declare
  fid   uuid := current_farm();
  role  text := my_role()::text;
  parts text[] := string_to_array(coalesce(p_name, ''), '/');
  h     harvest;
begin
  if fid is null or role is null then return false; end if;
  -- <farm id>/<harvest id>/<file name>, and nothing else.
  if array_length(parts, 1) is distinct from 3 or parts[1] <> fid::text
     or parts[2] !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
     or parts[3] !~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,159}$' then
    return false;
  end if;
  select * into h from harvest where id = parts[2]::uuid and farm_id = fid;
  if not found then return false; end if;
  if p_write then return role in ('owner', 'manager'); end if;
  return role in ('owner', 'manager', 'viewer')
      or (role = 'butcher' and h.butcher_released_at is not null);
end $_$;


--
-- Name: FUNCTION harvest_file_ok(p_name text, p_write boolean); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.harvest_file_ok(p_name text, p_write boolean) IS 'May the person signed in read (or, p_write, add and remove) this file of a harvest? The path is <farm id>/<harvest id>/<file name>. The butcher reads, and only a released harvest.';


--
-- Name: html_esc(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.html_esc(p text) RETURNS text
    LANGUAGE sql IMMUTABLE STRICT
    SET search_path TO 'public'
    AS $$
  select replace(replace(replace(replace(p, '&', '&amp;'), '<', '&lt;'), '>', '&gt;'), '"', '&quot;')
$$;


--
-- Name: import_asbv(date, jsonb, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.import_asbv(p_analysis_on date, p_rows jsonb, p_file_name text DEFAULT NULL::text, p_source text DEFAULT 'MERINOSELECT'::text) RETURNS jsonb
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $_$
declare
  run       uuid;
  farm      uuid := current_farm();
  flock     text;
  n_rows    int;
  n_matched int;
  n_values  int;
  unmatched jsonb;
begin
  -- A signed-in caller must be able to write. Run from the SQL editor or a
  -- seed (no sign-in), the farm comes from app.farm, as the seeds name it.
  if auth.uid() is not null and not coalesce(can_write(), false) then
    raise exception 'Only an owner or manager can load breeding values'
      using errcode = 'insufficient_privilege';
  end if;
  if farm is null then
    raise exception 'No farm: sign in, or set app.farm to the farm id first';
  end if;
  if jsonb_typeof(p_rows) <> 'array' then
    raise exception 'p_rows must be a JSON array';
  end if;
  select f.sg_flock_id into flock from farm f where f.id = farm;

  insert into asbv_run (analysis_on, source, file_name)
  values (p_analysis_on, p_source, p_file_name)
  returning id into run;

  if to_regclass('pg_temp._sg') is not null then drop table _sg; end if;
  create temp table _sg on commit drop as
  select r.ord,
         nullif(upper(regexp_replace(r.row ->> 'sg_id', '[^0-9A-Za-z]', '', 'g')), '') as sg_id,
         nullif(regexp_replace(r.row ->> 'eid',   '\D', '', 'g'), '') as eid,
         r.row -> 'values' as vals,
         null::uuid as animal_id
    from jsonb_array_elements(p_rows) with ordinality as r(row, ord);
  -- A fresh table has no statistics; without them every match is a loop.
  analyze _sg;

  -- 1. By Sheep Genetics ID
  update _sg s set animal_id = a.id
    from animal a
   where a.farm_id = farm and a.sg_id = s.sg_id;

  -- 2. By EID, spaces aside
  update _sg s set animal_id = m.id
    from (select s2.ord, min(a.id::text)::uuid as id, count(*) as n
            from _sg s2
            join animal a on a.farm_id = farm
                         and a.nlis_tag is not null
                         and regexp_replace(a.nlis_tag, '\D', '', 'g') = s2.eid
           where s2.animal_id is null and s2.eid is not null
           group by s2.ord) m
   where s.ord = m.ord and m.n = 1;

  -- 3. By tag: the last six digits of the ID, our own flock only
  update _sg s set animal_id = m.id
    from (select s2.ord, min(a.id::text)::uuid as id, count(*) as n
            from _sg s2
            join animal a on a.farm_id = farm
                         and a.species = 'sheep'
                         and ((a.origin <> 'reference' and a.herd_number = right(s2.sg_id, 6)::int
                               and (a.dob is null
                                    or extract(year from a.dob)::int = substr(s2.sg_id, 7, 4)::int))
                           or (a.origin =  'reference' and a.name = right(s2.sg_id, 6)))
           where s2.animal_id is null and s2.sg_id ~ '^\d{16}$'
             and left(s2.sg_id, 6) = flock
           group by s2.ord) m
   where s.ord = m.ord and m.n = 1;

  -- An animal found by EID or tag takes the ID Sheep Genetics gave it,
  -- unless another animal on the farm already holds it. One animal per
  -- ID, should the file name the same ID twice.
  update animal a set sg_id = s.sg_id
    from (select distinct on (sg_id) sg_id, animal_id
            from _sg
           where animal_id is not null and sg_id ~ '^[0-9A-Z]{16}$'
           order by sg_id, ord) s
   where a.id = s.animal_id
     and a.sg_id is distinct from s.sg_id
     and not exists (select 1 from animal o where o.farm_id = farm and o.sg_id = s.sg_id);

  insert into asbv (farm_id, run_id, animal_id, trait, value, accuracy)
  select distinct on (s.animal_id, upper(v.key))
         farm, run, s.animal_id, upper(v.key),
         (v.value ->> 0)::numeric,
         nullif(v.value ->> 1, '')::numeric::smallint
    from _sg s
    cross join lateral jsonb_each(s.vals) v
   where s.animal_id is not null
     and jsonb_typeof(v.value -> 0) = 'number'
   order by s.animal_id, upper(v.key), s.ord desc;
  get diagnostics n_values = row_count;

  select count(*), count(animal_id),
         coalesce(jsonb_agg(coalesce(sg_id, eid) order by ord) filter (where animal_id is null), '[]')
    into n_rows, n_matched, unmatched
    from _sg;

  update asbv_run set rows_in = n_rows, matched = n_matched where id = run;

  return jsonb_build_object(
    'run_id', run, 'rows', n_rows, 'matched', n_matched,
    'values', n_values, 'unmatched', unmatched);
end $_$;


--
-- Name: FUNCTION import_asbv(p_analysis_on date, p_rows jsonb, p_file_name text, p_source text); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.import_asbv(p_analysis_on date, p_rows jsonb, p_file_name text, p_source text) IS 'Loads one Sheep Genetics run for the caller''s farm. Returns the run id, rows, matched, values written and the IDs it could not place.';


--
-- Name: import_past_orders(text, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.import_past_orders(p_source text, p_rows jsonb) RETURNS jsonb
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare
  fid   uuid := current_farm();
  src   text := coalesce(nullif(trim(p_source), ''), 'squarespace');
  added int;
  again int;
begin
  if fid is null then
    raise exception 'No farm';
  end if;
  if auth.uid() is not null and not coalesce(can_write(), false) then
    raise exception 'Only an owner or a manager can load past orders';
  end if;
  if jsonb_typeof(p_rows) is distinct from 'array' then
    raise exception 'The orders must be a list';
  end if;

  with s as (
    select r.*
      from jsonb_to_recordset(p_rows) as r(
        ref text, email text, placed_at timestamptz, paid_status text, fulfil_status text,
        fulfilled_at timestamptz, cancelled_at timestamptz,
        subtotal_cents int, shipping_cents int, tax_cents int, refunded_cents int, total_cents int,
        ship_method text, lines jsonb,
        bill_name text, bill_street text, bill_suburb text, bill_state text, bill_postcode text, bill_phone text,
        ship_name text, ship_street text, ship_suburb text, ship_state text, ship_postcode text, ship_phone text,
        note text, payment_method text, payment_ref text)
     where nullif(trim(r.ref), '') is not null and r.placed_at is not null),
  up as (
    insert into past_order (farm_id, source, ref, customer_id, email, placed_at, paid_status, fulfil_status,
        fulfilled_at, cancelled_at, subtotal_cents, shipping_cents, tax_cents, refunded_cents, total_cents,
        ship_method, lines, bill_name, bill_street, bill_suburb, bill_state, bill_postcode, bill_phone,
        ship_name, ship_street, ship_suburb, ship_state, ship_postcode, ship_phone, note, payment_method, payment_ref)
    select fid, src, trim(s.ref),
           (select c.id from customer c
             where c.farm_id = fid and nullif(trim(s.email), '') is not null and lower(c.email) = lower(trim(s.email))
             order by c.created_at limit 1),
           nullif(lower(trim(s.email)), ''), s.placed_at, nullif(lower(s.paid_status), ''), nullif(lower(s.fulfil_status), ''),
           s.fulfilled_at, s.cancelled_at,
           coalesce(s.subtotal_cents, 0), coalesce(s.shipping_cents, 0), coalesce(s.tax_cents, 0),
           coalesce(s.refunded_cents, 0), coalesce(s.total_cents, 0),
           nullif(trim(s.ship_method), ''), coalesce(s.lines, '[]'::jsonb),
           nullif(s.bill_name, ''), nullif(s.bill_street, ''), nullif(s.bill_suburb, ''), nullif(s.bill_state, ''), nullif(s.bill_postcode, ''), nullif(s.bill_phone, ''),
           nullif(s.ship_name, ''), nullif(s.ship_street, ''), nullif(s.ship_suburb, ''), nullif(s.ship_state, ''), nullif(s.ship_postcode, ''), nullif(s.ship_phone, ''),
           nullif(s.note, ''), nullif(s.payment_method, ''), nullif(s.payment_ref, '')
      from s
    on conflict (farm_id, source, ref) do update set
        customer_id = coalesce(past_order.customer_id, excluded.customer_id),
        email = excluded.email, placed_at = excluded.placed_at,
        paid_status = excluded.paid_status, fulfil_status = excluded.fulfil_status,
        fulfilled_at = excluded.fulfilled_at, cancelled_at = excluded.cancelled_at,
        subtotal_cents = excluded.subtotal_cents, shipping_cents = excluded.shipping_cents, tax_cents = excluded.tax_cents,
        refunded_cents = excluded.refunded_cents, total_cents = excluded.total_cents,
        ship_method = excluded.ship_method, lines = excluded.lines,
        bill_name = excluded.bill_name, bill_street = excluded.bill_street, bill_suburb = excluded.bill_suburb,
        bill_state = excluded.bill_state, bill_postcode = excluded.bill_postcode, bill_phone = excluded.bill_phone,
        ship_name = excluded.ship_name, ship_street = excluded.ship_street, ship_suburb = excluded.ship_suburb,
        ship_state = excluded.ship_state, ship_postcode = excluded.ship_postcode, ship_phone = excluded.ship_phone,
        note = excluded.note, payment_method = excluded.payment_method, payment_ref = excluded.payment_ref
    returning (xmax = 0) as is_new)
  select count(*) filter (where is_new), count(*) filter (where not is_new) into added, again from up;

  return jsonb_build_object(
    'added', added, 'updated', again,
    'on_file', (select count(*) from past_order where farm_id = fid and source = src),
    'with_customer', (select count(*) from past_order where farm_id = fid and source = src and customer_id is not null),
    'without_customer', (select count(*) from past_order where farm_id = fid and source = src and customer_id is null));
end $$;


--
-- Name: FUNCTION import_past_orders(p_source text, p_rows jsonb); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.import_past_orders(p_source text, p_rows jsonb) IS 'Load orders recorded by an earlier shop into past_order. Safe to repeat: the same shop and order number is updated, not added twice. Each is tied to the customer with the same email, where there is one.';


--
-- Name: import_subscribers(text, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.import_subscribers(p_status text, p_rows jsonb) RETURNS jsonb
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $_$
declare
  n_rows    int;
  n_valid   int;
  n_added   int;
  n_changed int;
begin
  if p_status not in ('subscribed', 'unsubscribed', 'bounced') then
    raise exception 'A list is of subscribed, unsubscribed or bounced addresses';
  end if;
  if jsonb_typeof(p_rows) is distinct from 'array' then
    raise exception 'Nothing to import';
  end if;
  n_rows := jsonb_array_length(p_rows);

  with incoming as (
    select distinct on (lower(btrim(x ->> 'email')))
           lower(btrim(x ->> 'email'))                                as email,
           nullif(btrim(x ->> 'first_name'), '')                      as first_name,
           nullif(btrim(x ->> 'last_name'), '')                       as last_name,
           nullif(upper(btrim(x ->> 'state')), '')                    as state,
           nullif(x ->> 'opted_in_on', '')::timestamptz               as opted_in_on,
           coalesce(nullif(x ->> 'changed_on', '')::timestamptz, now()) as status_on,
           nullif(btrim(x ->> 'note'), '')                            as note,
           nullif(btrim(x ->> 'source'), '')                          as source
      from jsonb_array_elements(p_rows) as t(x)
     where btrim(coalesce(x ->> 'email', '')) ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'
     order by lower(btrim(x ->> 'email')), coalesce(nullif(x ->> 'changed_on', '')::timestamptz, now()) desc),
  added as (
    insert into subscriber (email, first_name, last_name, state, status, status_on, status_note, opted_in_on, source)
    select i.email, i.first_name, i.last_name, i.state, p_status, i.status_on, i.note, i.opted_in_on, i.source
      from incoming i
     where not exists (select 1 from subscriber s
                        where s.farm_id = current_farm() and lower(s.email) = i.email)
    returning 1),
  changed as (
    update subscriber s
       set first_name  = coalesce(s.first_name, i.first_name),
           last_name   = coalesce(s.last_name, i.last_name),
           state       = coalesce(s.state, i.state),
           opted_in_on = coalesce(s.opted_in_on, i.opted_in_on),
           source      = coalesce(s.source, i.source),
           status      = case when w.wins then p_status else s.status end,
           status_on   = case when w.wins then i.status_on else s.status_on end,
           status_note = case when w.wins then i.note else s.status_note end
      from (select n.*, e.id as sid,
                   (n.status_on > e.status_on
                      or (n.status_on = e.status_on and p_status <> 'subscribed')) as wins
              from incoming n
              join subscriber e on e.farm_id = current_farm() and lower(e.email) = n.email) i
     cross join lateral (select i.wins) w
     where s.id = i.sid
       and (   (w.wins and (s.status, s.status_on, s.status_note) is distinct from (p_status, i.status_on, i.note))
            or (s.first_name is null and i.first_name is not null)
            or (s.last_name  is null and i.last_name  is not null)
            or (s.state      is null and i.state      is not null)
            or (s.opted_in_on is null and i.opted_in_on is not null)
            or (s.source     is null and i.source     is not null))
    returning 1)
  select (select count(*) from incoming), (select count(*) from added), (select count(*) from changed)
    into n_valid, n_added, n_changed;

  return jsonb_build_object('rows', n_rows, 'added', n_added, 'changed', n_changed,
                            'unchanged', n_valid - n_added - n_changed,
                            'skipped', n_rows - n_valid);
end $_$;


--
-- Name: issue_invoice(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.issue_invoice(p_order uuid) RETURNS uuid
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare
  o    v_order%rowtype;
  c    customer%rowtype;
  days int;
  iid  uuid;
  addr text;
  ship text;
begin
  select * into o from v_order where id = p_order;
  if not found then
    raise exception 'No such order on this farm';
  end if;
  select * into c from customer where id = o.customer_id;
  select coalesce((select invoice_terms_days from farm_business where farm_id = o.farm_id), 14) into days;

  addr := concat_ws(E'\n', c.name, nullif(c.company, ''), nullif(c.street, ''),
            nullif(concat_ws('  ', concat_ws(' ', nullif(c.suburb, ''), nullif(c.state, '')), nullif(c.postcode, '')), ''));
  ship := case when o.fulfilment = 'delivery' then
            concat_ws(E'\n', o.to_name, nullif(o.to_street, ''),
              nullif(concat_ws('  ', concat_ws(' ', nullif(o.to_suburb, ''), nullif(o.to_state, '')), nullif(o.to_postcode, '')), ''))
          end;

  -- (89) One invoice an order. If it has one that is not void, that one is
  -- brought up to date: where it is going and every line are the order's
  -- again. Its number, its dates, who it is billed to and its note stay.
  select i.id into iid from invoice i
   where i.order_id = o.id and not i.void
   order by i.invoice_no desc limit 1;
  if iid is not null then
    update invoice
       set ship_to  = ship,
           ship_on  = case when o.fulfilment = 'delivery' then o.deliver_on end,
           ship_via = case when o.fulfilment = 'delivery' then coalesce(nullif(o.carrier, ''), 'Blackbird') end,
           tracking = o.tracking_url
     where id = iid;
    delete from invoice_line where invoice_id = iid;
  else
    insert into invoice (order_id, customer_id, due_on, bill_to, ship_to, ship_on, ship_via, tracking)
    values (o.id, o.customer_id, farm_today() + days, addr, ship,
            case when o.fulfilment = 'delivery' then o.deliver_on end,
            case when o.fulfilment = 'delivery' then coalesce(nullif(o.carrier, ''), 'Blackbird') end,
            o.tracking_url)
    returning id into iid;
  end if;

  insert into invoice_line (invoice_id, description, qty, rate_cents, gst_rate, sort)
  select iid, l.description, l.qty, l.unit_cents, l.gst_rate, l.sort * 10
    from order_line l where l.order_id = o.id;

  insert into invoice_line (invoice_id, description, qty, rate_cents, gst_rate, sort)
  select iid, 'Discount — ' || l.description, 1, -l.discount_cents, l.gst_rate, l.sort * 10 + 1
    from order_line l where l.order_id = o.id and l.discount_cents > 0;

  if o.delivery_fee_cents > 0 then
    insert into invoice_line (invoice_id, description, qty, rate_cents, gst_rate, shipping, sort)
    values (iid, 'Shipping', 1, o.delivery_fee_cents, 10, true, 10000);
  end if;
  return iid;
end $$;


--
-- Name: joining_season(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.joining_season() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
begin
  if new.due_on is not null then
    new.season := season_of(new.due_on);
  end if;
  return new;
end $$;


--
-- Name: log_paddock_geometry(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.log_paddock_geometry() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
begin
  if old.geometry is distinct from new.geometry then
    insert into paddock_geometry_log (paddock_id, geometry, area_ha, valid_from)
    values (old.id, old.geometry, old.area_ha, old.created_at);
  end if;
  return new;
end $$;


--
-- Name: log_record_change(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.log_record_change() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if tg_op = 'UPDATE' then
    if to_jsonb(old) - 'created_at' = to_jsonb(new) - 'created_at' then
      return new;
    end if;
    insert into record_change_log (table_name, row_id, action, old_row, new_row, farm_id)
    values (tg_table_name, old.id, 'update', to_jsonb(old), to_jsonb(new),
            coalesce((to_jsonb(old) ->> 'farm_id')::uuid, current_farm()));
    return new;
  else
    insert into record_change_log (table_name, row_id, action, old_row, farm_id)
    values (tg_table_name, old.id, 'delete', to_jsonb(old),
            coalesce((to_jsonb(old) ->> 'farm_id')::uuid, current_farm()));
    return old;
  end if;
end $$;


--
-- Name: mail_card(uuid, text, text, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mail_card(p_farm uuid, p_preview text, p_head text, p_lead text, p_inner text) RETURNS text
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
declare
  sans    constant text := '-apple-system,''Segoe UI'',Helvetica,Arial,sans-serif';
  serif   constant text := 'Georgia,''Times New Roman'',serif';
  f       farm%rowtype;
  b       farm_business%rowtype;
  v_site  text;
  v_logo  text;
  v_tel   text;
  v_head  text := nullif(btrim(coalesce(p_head, '')), '');
  v_lead  text := nullif(btrim(coalesce(p_lead, '')), '');
begin
  select * into f from farm where id = p_farm;
  select * into b from farm_business where farm_id = p_farm;
  v_site := 'https://' || nullif(btrim(regexp_replace(lower(b.website), '^https?://', ''), ' /'), '');
  v_logo := case when b.mail_logo_url ~ '^https://[^\s<>"]+$' then b.mail_logo_url end;
  v_tel  := nullif(regexp_replace(coalesce(b.phone, ''), '[^0-9+]', '', 'g'), '');

  return coalesce('<div style="display:none;max-height:0;overflow:hidden;mso-hide:all;font-size:1px;line-height:1px;color:#ffffff">'
                  || html_esc(nullif(btrim(coalesce(p_preview, '')), '')) || '</div>', '')
    || '<table role="presentation" align="center" width="600" cellpadding="0" cellspacing="0" '
    || 'style="width:100%;max-width:600px;margin:0 auto;border-collapse:collapse;border:1px solid #dfe4dc;background:#ffffff">'

    -- who it is from
    || '<tr><td align="center" style="padding:26px 24px 14px;font-family:' || serif || ';font-size:22px;font-weight:bold;color:#16211b">'
    || coalesce('<a href="' || html_esc(v_site) || '/" style="text-decoration:none;color:#16211b">', '')
    || coalesce('<img src="' || html_esc(v_logo) || '" width="132" alt="' || html_esc(f.name)
                || '" style="display:block;border:0;width:132px;height:auto;margin:0 auto">', html_esc(f.name), '')
    || case when v_site is not null then '</a>' else '' end
    || '</td></tr>'

    -- the heading and the line under it
    || case when v_head is null and v_lead is null then '' else
         '<tr><td align="center" style="padding:8px 28px 22px;font-family:' || serif || ';color:#16211b">'
         || coalesce('<h1 style="margin:0 0 10px;font-size:30px;line-height:1.2;font-weight:bold;color:#16211b">'
                     || html_esc(v_head) || '</h1>', '')
         || coalesce('<p style="margin:0;font-size:18px;line-height:1.4;color:#16211b">' || v_lead || '</p>', '')
         || '</td></tr>' end

    -- the words
    || '<tr><td style="padding:22px 28px 10px;border-top:1px solid #dfe4dc;font-family:' || sans
    || ';font-size:16px;line-height:1.6;color:#2b352f;overflow-wrap:anywhere;word-break:break-word">'
    || coalesce(p_inner, '')
    || '</td></tr>'

    -- who it is from, again, where a reader looks for it
    || '<tr><td align="center" style="padding:20px 28px 22px;background:#16211b;font-family:' || sans
    || ';font-size:12px;line-height:1.6;color:#aab7af;overflow-wrap:anywhere;word-break:break-word">'
    || '<p style="margin:0;color:#ffffff"><b>' || coalesce(html_esc(f.name), '') || '</b>'
    || coalesce(' &nbsp;&middot;&nbsp; <a href="tel:' || html_esc(v_tel) || '" style="color:#ffffff;text-decoration:none">'
                || html_esc(nullif(btrim(b.phone), '')) || '</a>', '')
    || coalesce(' &nbsp;&middot;&nbsp; <a href="mailto:' || html_esc(nullif(btrim(b.email), ''))
                || '" style="color:#ffffff;text-decoration:none">' || html_esc(nullif(btrim(b.email), '')) || '</a>', '')
    || coalesce(' &nbsp;&middot;&nbsp; <a href="' || html_esc(v_site) || '/" style="color:#ffffff;text-decoration:none">'
                || html_esc(nullif(btrim(b.website), '')) || '</a>', '')
    || '</p></td></tr></table>';
end $_$;


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: mail; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.mail (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    farm_id uuid NOT NULL,
    kind text NOT NULL,
    order_id uuid,
    invoice_id uuid,
    from_email text NOT NULL,
    from_name text NOT NULL,
    to_email text NOT NULL,
    to_name text,
    reply_to text,
    subject text NOT NULL,
    body_text text NOT NULL,
    body_html text NOT NULL,
    status text DEFAULT 'queued'::text NOT NULL,
    attempts integer DEFAULT 0 NOT NULL,
    error text,
    asked_by uuid DEFAULT auth.uid(),
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    queued_at timestamp with time zone DEFAULT now() NOT NULL,
    claimed_at timestamp with time zone,
    sent_at timestamp with time zone,
    campaign_id uuid,
    subscriber_id uuid,
    unsubscribe_url text,
    payment_id uuid,
    CONSTRAINT mail_kind_check CHECK ((kind = ANY (ARRAY['order'::text, 'order_notice'::text, 'invoice'::text, 'test'::text, 'campaign'::text, 'delivery'::text, 'receipt'::text]))),
    CONSTRAINT mail_status_check CHECK ((status = ANY (ARRAY['queued'::text, 'sending'::text, 'sent'::text, 'failed'::text])))
);


--
-- Name: TABLE mail; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.mail IS 'Every email the system was asked to send, the words it used, and whether it went. Written by functions, sent by supabase/functions/send-mail.';


--
-- Name: COLUMN mail.unsubscribe_url; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.mail.unsubscribe_url IS 'For an email to the list: this recipient''s own unsubscribe link, which the sender also gives to the mail program.';


--
-- Name: COLUMN mail.payment_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.mail.payment_id IS 'For a receipt: the payment it acknowledges (97).';


--
-- Name: mail_claim(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mail_claim(p_limit integer DEFAULT 10) RETURNS SETOF public.mail
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: mail_done(uuid, boolean, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mail_done(p_id uuid, p_ok boolean, p_error text DEFAULT NULL::text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  m mail;
begin
  update mail
     set status  = case when p_ok then 'sent' else 'failed' end,
         sent_at = case when p_ok then now() end,
         error   = case when p_ok then null else left(coalesce(nullif(btrim(p_error), ''), 'Not sent'), 500) end
   where id = p_id and status = 'sending'
  returning * into m;
  if found and p_ok and m.kind = 'invoice' and m.invoice_id is not null then
    update invoice set sent_on = farm_today() where id = m.invoice_id and sent_on is null;
  end if;
end $$;


--
-- Name: mail_frame(uuid, text, boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mail_frame(p_farm uuid, p_inner text, p_full boolean) RETURNS text
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select '<div style="font-family:-apple-system,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:1.5;color:#222222;max-width:640px">'
      || p_inner
      || '<p style="margin:28px 0 0;padding-top:12px;border-top:1px solid #dddddd;font-size:13px;color:#666666">'
      || replace(html_esc(mail_sign(p_farm, p_full)), E'\n', '<br>')
      || '</p></div>'
$$;


--
-- Name: mail_invoice(uuid, text, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mail_invoice(p_invoice uuid, p_to text DEFAULT NULL::text, p_subject text DEFAULT NULL::text, p_message text DEFAULT NULL::text) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: mail_order(uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mail_order(p_order uuid, p_to text DEFAULT NULL::text) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if current_farm() is null or not can_write() then
    raise exception 'Only someone who records for this farm can send its email';
  end if;
  if not exists (select 1 from customer_order where id = p_order and farm_id = current_farm()) then
    raise exception 'No such order on this farm';
  end if;
  return queue_order_mail(p_order, true, false, p_to);
end $$;


--
-- Name: mail_out_for_delivery(uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mail_out_for_delivery(p_order uuid, p_to text DEFAULT NULL::text) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
declare
  o       v_order%rowtype;
  f       farm%rowtype;
  b       farm_business%rowtype;
  v_who   text;
  v_first text;
  v_day   date;      -- when it is expected, if that is still to come
  v_track text;      -- the tracking link, if it is one
  v_next  text;      -- what follows the news: the day, or that there is none
  v_cant  text;      -- what to do if it cannot be received
  addr    text;
  it_t    text;      -- the lines, as text
  it_r    text;      -- and as rows
  facts_t text;
  facts_h text;
  btn     text;
  t       text;
  body    text;
  sans    constant text := '-apple-system,''Segoe UI'',Helvetica,Arial,sans-serif';
  p0      constant text := '<p style="margin:0 0 14px">';
  h2      constant text := '<p style="margin:26px 0 10px;font-family:Georgia,''Times New Roman'',serif;'
                        || 'font-size:20px;line-height:1.3;font-weight:bold;color:#16211b">';
  tbl     constant text := '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" '
                        || 'style="width:100%;border-collapse:collapse;font-size:16px;line-height:1.5';
  box     constant text := '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" '
                        || 'style="width:100%;border-collapse:collapse;margin:18px 0 0"><tr>'
                        || '<td style="padding:12px 16px;background:#f3f6f1;border-left:4px solid #1d5c33;'
                        || 'font-size:15px;line-height:1.5;color:#2b352f">';
  box_end constant text := '</td></tr></table>';
begin
  if current_farm() is null or not can_write() then
    raise exception 'Only someone who records for this farm can send its email';
  end if;
  select * into o from v_order where id = p_order and farm_id = current_farm();
  if not found then
    raise exception 'No such order on this farm';
  end if;
  if o.fulfilment <> 'delivery' then
    raise exception 'Order % is a pick-up, not a delivery', o.ref;
  end if;
  if o.status = 'cancelled' then
    raise exception 'Order % is cancelled', o.ref;
  end if;
  if coalesce(nullif(btrim(p_to), ''), nullif(o.customer_email, '')) is null then
    raise exception '% has no email address', o.customer_name;
  end if;
  select * into f from farm where id = o.farm_id;
  select * into b from farm_business where farm_id = o.farm_id;

  -- Greeted as the confirmation greets them (76).
  v_who   := case when o.source = 'web' then o.to_name else o.customer_name end;
  v_first := split_part(btrim(v_who), ' ', 1);

  -- The day typed on the order, else the carrier's first run there (88).
  -- That one does not move with the calendar, so a day gone by is left out.
  v_day := coalesce(o.deliver_on, o.expected_on);
  if v_day < farm_today() then
    v_day := null;
  end if;
  v_track := case when btrim(o.tracking_url) ~ '^https://[^\s<>"]+$' then btrim(o.tracking_url) end;
  v_next  := case when v_day is not null then 'Here is when to expect it and where it is going.'
                  else 'The carrier delivers on its next run to your area. Here is where it is going.' end;
  v_cant  := 'If nobody can be there to receive it, or the address is not right, reply to this email'
          || coalesce(' or call us on ' || nullif(btrim(b.phone), ''), '') || ' as soon as you can.';

  addr := concat_ws(E'\n', o.to_name, nullif(o.to_street, ''),
            nullif(concat_ws(' ', nullif(o.to_suburb, ''), nullif(o.to_state, ''), nullif(o.to_postcode, '')), ''),
            'Instructions: ' || nullif(o.ship_instructions, ''));

  select string_agg(l.qty || ' × ' || l.description
                      || coalesce(' — packed weight ' || qty_text(l.actual_kg) || ' kg', ''),
                    E'\n' order by l.sort, l.created_at),
         string_agg('<tr><td style="padding:10px 0;border-top:1px solid #dfe4dc"><b style="color:#16211b">'
                      || l.qty || ' &times; ' || html_esc(l.description) || '</b>'
                      || coalesce('<br><span style="font-size:14px;color:#5b665f">Packed weight '
                                  || qty_text(l.actual_kg) || ' kg</span>', '') || '</td></tr>',
                    '' order by l.sort, l.created_at)
    into it_t, it_r
    from order_line l
   where l.order_id = o.id;

  select string_agg(x.label || ': ' || x.val, E'\n' order by x.n),
         string_agg('<tr><td style="padding:9px 12px 9px 0;border-top:1px solid #dfe4dc;color:#5b665f">' || x.label || '</td>'
                    || '<td align="right" style="padding:9px 0;border-top:1px solid #dfe4dc;'
                    || 'font-weight:bold;color:#16211b">' || html_esc(x.val) || '</td></tr>', '' order by x.n)
    into facts_t, facts_h
    from (values (1, 'Expected',     day_text(v_day)),
                 (2, 'Carrier',      nullif(btrim(o.carrier), '')),
                 (3, 'Tracking no.', nullif(btrim(o.carrier_no), '')),
                 (4, 'Cartons',      nullif(o.cartons, 0)::text),
                 (5, 'Order',        o.ref)) as x(n, label, val)
   where x.val is not null;

  t := 'Hi ' || v_first || ',' || E'\n\n'
    || 'Butchering is complete and your order ' || o.ref || ' is out for delivery. ' || v_next || E'\n\n'
    || facts_t || E'\n'
    || coalesce('Track your delivery: ' || v_track || E'\n', '')
    || E'\n' || 'Delivering to:' || E'\n' || addr || E'\n\n'
    || coalesce('Your order' || E'\n' || it_t || E'\n\n', '')
    || v_cant || E'\n\n'
    || 'Questions? Reply to this email and mention ' || o.ref || '.' || E'\n\n'
    || mail_sign(o.farm_id, false);

  -- The button is 83's; without a link there is none.
  btn := '<table role="presentation" align="center" cellpadding="0" cellspacing="0" style="margin:22px auto 4px"><tr>'
      || '<td align="center" bgcolor="#1d5c33" style="background:#1d5c33;border-radius:4px">'
      || '<a href="' || html_esc(v_track) || '" style="display:inline-block;padding:13px 30px;font-family:' || sans
      || ';font-size:16px;font-weight:bold;color:#ffffff;text-decoration:none">Track your delivery</a>'
      || '</td></tr></table>';

  body := p0 || 'Hi ' || html_esc(v_first) || ',</p>'
    || p0 || html_esc(v_next) || '</p>'
    || tbl || ';border-bottom:1px solid #dfe4dc">' || facts_h || '</table>'
    || coalesce(btn, '')
    || box || '<b style="color:#16211b">Delivering to</b><br>' || replace(html_esc(addr), E'\n', '<br>') || box_end
    || coalesce(h2 || 'Your order</p>' || tbl || ';border-bottom:1px solid #dfe4dc">' || it_r || '</table>', '')
    || '<p style="margin:22px 0 14px">' || html_esc(v_cant) || '</p>'
    || p0 || 'Questions? Reply to this email and mention <b>' || html_esc(o.ref) || '</b>.</p>';

  return mail_put(o.farm_id, 'delivery', o.id, null,
                  coalesce(nullif(btrim(p_to), ''), o.customer_email), v_who, null,
                  'Your ' || f.name || ' order ' || o.ref || ' is out for delivery',
                  t,
                  mail_card(o.farm_id,
                            'Butchering is complete and order ' || o.ref || ' is out for delivery.'
                              || coalesce(' Expected ' || day_text(v_day) || '.', ''),
                            'Your order is on its way',
                            'Butchering is complete and order <b>' || html_esc(o.ref) || '</b> is out for delivery.',
                            body));
end $_$;


--
-- Name: mail_put(uuid, text, uuid, uuid, text, text, text, text, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mail_put(p_farm uuid, p_kind text, p_order uuid, p_invoice uuid, p_to text, p_to_name text, p_reply_to text, p_subject text, p_text text, p_html text) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
declare
  ok     constant text := '^[^@\s<>,;:"()\[\]\\]+@[a-z0-9.-]+\.[a-z]{2,}$';
  v_from text;
  v_name text;
  v_to   text := lower(btrim(coalesce(p_to, '')));
  v_rep  text := nullif(lower(btrim(coalesce(p_reply_to, ''))), '');
  mid    uuid;
begin
  select nullif(lower(btrim(b.email)), ''), f.name into v_from, v_name
    from farm f left join farm_business b on b.farm_id = f.id
   where f.id = p_farm;
  if v_from is null then
    raise exception 'Add the farm''s email address in Sales → Settings first';
  end if;
  if length(v_to) > 200 or v_to !~ ok then
    raise exception '“%” does not look like an email address', coalesce(p_to, '');
  end if;
  if v_rep is not null and (length(v_rep) > 200 or v_rep !~ ok) then
    v_rep := null;
  end if;

  insert into mail (farm_id, kind, order_id, invoice_id, from_email, from_name,
                    to_email, to_name, reply_to, subject, body_text, body_html)
  values (p_farm, p_kind, p_order, p_invoice, v_from, v_name, v_to,
          nullif(btrim(regexp_replace(coalesce(p_to_name, ''), '[\r\n\t]+', ' ', 'g')), ''),
          v_rep,
          left(btrim(regexp_replace(p_subject, '[\r\n\t]+', ' ', 'g')), 200),
          p_text, p_html)
  returning id into mid;
  return mid;
end $_$;


--
-- Name: mail_receipt(uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mail_receipt(p_payment uuid, p_to text DEFAULT NULL::text) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
declare
  p       order_payment%rowtype;
  o       v_order%rowtype;
  f       farm%rowtype;
  b       farm_business%rowtype;
  v_first text;
  v_got   text;      -- A$412.50
  v_final boolean;   -- weighed, or nothing was a deposit: what is owing is owing now
  v_left  text;      -- what is left to pay, in a sentence
  v_msg   text;
  facts_t text;
  facts_h text;
  sums_t  text;
  sums_h  text;
  t       text;
  body    text;
  mid     uuid;
  tbl     constant text := 'width="100%" cellpadding="0" cellspacing="0" style="width:100%;border-collapse:collapse;'
                        || 'font-family:-apple-system,''Segoe UI'',Helvetica,Arial,sans-serif;line-height:1.5;color:#2b352f';
  sum_l   constant text := 'width:1%;white-space:nowrap;padding:4px 0;color:#5b665f';
  sum_v   constant text := 'width:1%;white-space:nowrap;padding:4px 0 4px 28px';
  sum_s   constant text := ';padding-top:10px;border-top:2px solid #16211b;font-weight:bold;color:#16211b';
begin
  if current_farm() is null or not can_write() then
    raise exception 'Only someone who records for this farm can send its email';
  end if;
  select * into p from order_payment where id = p_payment and farm_id = current_farm();
  if not found then
    raise exception 'No such payment on this farm';
  end if;
  if p.amount_cents <= 0 then
    raise exception 'That is a refund. A receipt is for a payment';
  end if;
  select * into o from v_order where id = p.order_id;
  if coalesce(nullif(btrim(p_to), ''), nullif(o.customer_email, '')) is null then
    raise exception '% has no email address', o.customer_name;
  end if;
  select * into f from farm where id = o.farm_id;
  select * into b from farm_business where farm_id = o.farm_id;

  v_first := split_part(btrim(o.customer_name), ' ', 1);
  v_got   := 'A' || money_text(p.amount_cents);
  -- (89, 97) Until an order is out for delivery or complete, only its
  -- deposit has been asked for and the rest waits on the weights.
  v_final := o.status in ('out_for_delivery', 'complete') or o.deposit_cents = 0;
  v_left  := case when o.due_cents <= 0 then 'Paid in full, with thanks.'
                  when v_final then 'A' || money_text(o.due_cents) || ' is still owing'
                                    || coalesce(' on invoice ' || nullif(o.invoices, ''), '') || '.'
                  else 'The balance is invoiced once your order is packed and weighed.' end;
  v_msg   := 'Hi ' || v_first || ',' || E'\n\n'
          || 'Thank you — we have received your payment of ' || money_text(p.amount_cents)
          || ' for order ' || o.ref || '. This is your receipt.';

  select string_agg(x.label || ': ' || x.val, E'\n' order by x.n),
         string_agg('<tr><td style="padding:9px 12px 9px 0;border-top:1px solid #dfe4dc;color:#5b665f">' || x.label || '</td>'
                    || '<td align="right" style="padding:9px 0;border-top:1px solid #dfe4dc;white-space:nowrap;'
                    || 'font-weight:bold;color:#16211b">' || html_esc(x.val) || '</td></tr>', '' order by x.n)
    into facts_t, facts_h
    from (values (1, 'Received',  v_got),
                 (2, 'Date',      to_char(p.paid_on, 'DD/MM/YYYY')),
                 (3, 'Paid by',   case p.method when 'bank' then 'Bank transfer' when 'card' then 'Card'
                                                when 'cash' then 'Cash' end),
                 (4, 'Reference', nullif(btrim(p.reference), '')),
                 (5, 'Order',     o.ref),
                 (6, 'Invoice',   nullif(o.invoices, ''))) as x(n, label, val)
   where x.val is not null;

  -- The order's total, each payment taken off it (a refund put back), and what is left.
  select string_agg(rpad(s.label, 22) || s.val, E'\n' order by s.n),
         string_agg('<tr><td>&nbsp;</td>'
                    || '<td align="right" style="' || sum_l || case when s.strong then sum_s else '' end || '">' || s.label || '</td>'
                    || '<td align="right" style="' || sum_v || case when s.strong then sum_s || ';font-size:18px' else '' end || '">' || s.val || '</td></tr>',
                    '' order by s.n)
    into sums_t, sums_h
    from (select 0::numeric as n, 'Order total'::text as label, amount_text(o.total_cents) as val, false as strong
          union all
          select 0.5, 'Includes GST', amount_text(o.gst_cents), false
           where o.gst_cents > 0
          union all
          select row_number() over (order by y.paid_on, y.created_at),
                 case when y.amount_cents < 0 then 'Refunded ' else 'Paid ' end || to_char(y.paid_on, 'DD/MM/YYYY'),
                 case when y.amount_cents < 0 then amount_text(-y.amount_cents) else '-' || amount_text(y.amount_cents) end,
                 false
            from order_payment y
           where y.order_id = o.id
          union all
          select 1000000,
                 case when o.due_cents < 0 then 'In credit' when v_final then 'Balance owing' else 'Balance owing later' end,
                 'A' || money_text(abs(o.due_cents)), true) s;

  t := v_msg || E'\n\n'
    || '----------------------------------------' || E'\n'
    || 'RECEIPT' || E'\n'
    || facts_t || E'\n\n'
    || sums_t || E'\n\n'
    || v_left || E'\n'
    || '----------------------------------------' || E'\n'
    || mail_sign(o.farm_id, true);

  body := para_html(v_msg)
    || '<table role="presentation" ' || tbl || ';margin:8px 0 0;border-bottom:1px solid #dfe4dc;font-size:16px">' || facts_h || '</table>'
    || '<table role="presentation" ' || tbl || ';margin:18px 0 0;font-size:15px">' || sums_h || '</table>'
    || '<p style="margin:12px 0 0;font-size:14px;line-height:1.5;color:#5b665f;text-align:right">' || html_esc(v_left) || '</p>'
    || '<p style="margin:22px 0 14px;font-size:13px;line-height:1.5;color:#5b665f"><b style="color:#16211b">'
    || coalesce(html_esc(f.name), '') || '</b>'
    || coalesce(' &nbsp;&middot;&nbsp; ABN ' || html_esc(nullif(btrim(b.abn), '')), '')
    || coalesce('<br>' || html_esc(nullif(btrim(f.address), '')), '') || '</p>';

  mid := mail_put(o.farm_id, 'receipt', o.id, null,
                  coalesce(nullif(btrim(p_to), ''), o.customer_email), o.customer_name, null,
                  'Receipt from ' || f.name || ' — order ' || o.ref,
                  t,
                  mail_card(o.farm_id,
                            'We have received ' || v_got || ' for order ' || o.ref || '. ' || v_left,
                            'Receipt',
                            'Payment received: <b>' || v_got || '</b>',
                            body));
  update mail set payment_id = p.id where id = mid;
  return mid;
end $_$;


--
-- Name: mail_retry(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mail_retry(p_id uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if current_farm() is null or not can_write() then
    raise exception 'Only someone who records for this farm can send its email';
  end if;
  update mail set status = 'queued', queued_at = now(), error = null
   where id = p_id and farm_id = current_farm() and status = 'failed';
  if not found then
    raise exception 'That email is not waiting to be tried again';
  end if;
end $$;


--
-- Name: mail_sign(uuid, boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mail_sign(p_farm uuid, p_full boolean) RETURNS text
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select concat_ws(E'\n', f.name,
           case when p_full then nullif(f.address, '') end,
           nullif(concat_ws(' · ', nullif(b.phone, ''), nullif(b.email, ''), nullif(b.website, '')), ''),
           case when p_full then 'ABN ' || nullif(b.abn, '') end)
    from farm f left join farm_business b on b.farm_id = f.id
   where f.id = p_farm
$$;


--
-- Name: mail_test(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.mail_test() RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  fid uuid := current_farm();
  v_email text;
  v_name  text;
  t text;
begin
  if fid is null or my_role()::text is distinct from 'owner' then
    raise exception 'Only an owner can test the farm''s email';
  end if;
  select nullif(btrim(b.email), ''), f.name into v_email, v_name
    from farm f left join farm_business b on b.farm_id = f.id
   where f.id = fid;
  if v_email is null then
    raise exception 'Add the farm''s email address in Sales → Settings first';
  end if;
  t := 'If you are reading this in the ' || v_email || ' inbox, email from the sales system is working.'
    || E'\n\n' || 'Order confirmations and invoices will come from this address, and copies will be in its Sent folder.';
  return mail_put(fid, 'test', null, null, v_email, v_name, null,
                  'Test email from ' || v_name || ' sales', t || E'\n\n' || mail_sign(fid, false),
                  mail_frame(fid, para_html(t), false));
end $$;


--
-- Name: money_text(numeric); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.money_text(p_cents numeric) RETURNS text
    LANGUAGE sql STABLE STRICT
    SET search_path TO 'public'
    AS $_$
  select case when p_cents < 0 then '-' else '' end || '$' || btrim(to_char(abs(p_cents) / 100.0, '999,999,990.00'))
$_$;


--
-- Name: move_animals(uuid[], uuid, date, text, boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.move_animals(p_animal_ids uuid[], p_paddock_id uuid, p_on date DEFAULT public.farm_today(), p_reason text DEFAULT NULL::text, p_ignore_withhold boolean DEFAULT false) RETURNS integer
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare
  n       int;
  blocked text;
begin
  blocked := paddock_graze_block(p_paddock_id, p_on);

  if blocked is not null and not p_ignore_withhold then
    raise exception 'Spray withholding period. %', blocked
      using errcode = 'BF001',
            hint    = 'Call again with p_ignore_withhold => true to move them anyway.';
  end if;

  -- An override is a decision, so it goes on the record next to the
  -- reason someone typed, not into a log nobody reads.
  if blocked is not null then
    p_reason := trim(both ' ' from coalesce(p_reason, '') ||
                     ' [moved inside spray withholding period]');
  end if;

  update paddock_stay set moved_out = p_on
   where animal_id = any(p_animal_ids) and moved_out is null and moved_in <= p_on;

  insert into paddock_stay (animal_id, paddock_id, moved_in, reason)
  select unnest(p_animal_ids), p_paddock_id, p_on, p_reason;

  get diagnostics n = row_count;
  return n;
end $$;


--
-- Name: FUNCTION move_animals(p_animal_ids uuid[], p_paddock_id uuid, p_on date, p_reason text, p_ignore_withhold boolean); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.move_animals(p_animal_ids uuid[], p_paddock_id uuid, p_on date, p_reason text, p_ignore_withhold boolean) IS 'Move stock, closing the old stay. Refuses a paddock under a spray grazing withhold unless overridden.';


--
-- Name: my_role(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.my_role() RETURNS public.farm_role_t
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
  select m.role
    from farm_member m
   where m.user_id = auth.uid()
     and m.farm_id = current_farm()
     and m.active
$$;


--
-- Name: next_invoice_no(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.next_invoice_no() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if new.invoice_no is null then
    perform pg_advisory_xact_lock(hashtext('invoice_no'), hashtext(new.farm_id::text));
    select greatest(coalesce(max(i.invoice_no), 0) + 1,
                    coalesce((select b.first_invoice_no from farm_business b
                               where b.farm_id = new.farm_id), 1))
      into new.invoice_no
      from invoice i where i.farm_id = new.farm_id;
  end if;
  return new;
end $$;


--
-- Name: next_order_no(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.next_order_no() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if new.order_no is null then
    perform pg_advisory_xact_lock(hashtext('customer_order_no'), hashtext(new.farm_id::text));
    select coalesce(max(order_no), 0) + 1 into new.order_no
      from customer_order where farm_id = new.farm_id;
  end if;
  return new;
end $$;


--
-- Name: order_ref(text, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.order_ref(p_prefix text, p_no integer) RETURNS text
    LANGUAGE sql IMMUTABLE
    SET search_path TO 'public'
    AS $$
  select coalesce(nullif(p_prefix, ''), 'BF') || '-' ||
         case when p_no < 10000 then lpad(p_no::text, 4, '0') else p_no::text end
$$;


--
-- Name: paddock_graze_block(uuid, date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.paddock_graze_block(p_paddock_id uuid, p_on date DEFAULT public.farm_today()) RETURNS text
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $$
  select case when count(*) = 0 then null else
    -- A mix can carry a known withhold AND a product nobody wrote one
    -- down for. Both are true, so both are said: the known date is not
    -- a clearance while an unrecorded product sits beside it.
    format('%s was sprayed with %s on %s.%s%s',
      max(p.name),
      string_agg(distinct sp.product_name, ', '),
      to_char(max(se.applied_on), 'DD Mon YYYY'),
      case when max(se.applied_on + sp.graze_withhold_days) is not null
           then ' Grazing is withheld until '
                || to_char(max(se.applied_on + sp.graze_withhold_days), 'DD Mon YYYY') || '.'
           else '' end,
      case when bool_or(sp.graze_withhold_days is null)
           then ' One of the products has no grazing withholding period recorded.'
           else '' end)
  end
  from spray_event   se
  join spray_paddock pk on pk.spray_event_id = se.id
  join spray_product sp on sp.spray_event_id = se.id
  join paddock       p  on p.id = pk.paddock_id
  where pk.paddock_id = p_paddock_id
    and se.applied_on <= p_on
    and ( se.applied_on + sp.graze_withhold_days > p_on
       or (sp.graze_withhold_days is null and se.applied_on > p_on - 60) )
$$;


--
-- Name: FUNCTION paddock_graze_block(p_paddock_id uuid, p_on date); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.paddock_graze_block(p_paddock_id uuid, p_on date) IS 'Why stock should not go into this paddock on this date, or NULL if they can.';


--
-- Name: para_html(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.para_html(p text) RETURNS text
    LANGUAGE sql IMMUTABLE
    SET search_path TO 'public'
    AS $$
  select coalesce(string_agg('<p style="margin:0 0 14px">'
                    || replace(html_esc(btrim(x, E' \n\t')), E'\n', '<br>') || '</p>', '' order by n), '')
    from regexp_split_to_table(replace(coalesce(p, ''), E'\r', ''), E'\n[ \t]*\n+') with ordinality as t(x, n)
   where btrim(x, E' \n\t') <> ''
$$;


--
-- Name: place_order(text, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.place_order(p_farm text, p jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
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
end $_$;


--
-- Name: plain_line(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.plain_line(p text) RETURNS text
    LANGUAGE sql IMMUTABLE
    SET search_path TO 'public'
    AS $$
  select replace(
           regexp_replace(
             regexp_replace(p, '\[([^\]\n]+)\]\((https://[^\s()<>]+)\)', '\1: \2', 'g'),
             '^##\s+', ''),
           '**', '')
$$;


--
-- Name: plan_backups_not_needed(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.plan_backups_not_needed() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if new.outcome in ('in_calf', 'calved')
     and old.outcome is distinct from new.outcome then
    update planned_joining
       set cancelled_on = coalesce(new.tested_on, farm_today())
     where dam_id = new.dam_id
       and season = new.season
       and attempt > new.attempt
       and joining_id is null
       and cancelled_on is null;
  end if;
  return new;
end $$;


--
-- Name: plan_fulfilled(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.plan_fulfilled() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  answered uuid;
begin
  select id into answered
    from planned_joining
   where dam_id = new.dam_id
     and season = new.season
     and joining_id is null
     and cancelled_on is null
   order by (attempt = new.attempt) desc, attempt
   limit 1;

  if answered is null then return new; end if;

  update planned_joining set joining_id = new.id where id = answered;

  update planned_joining
     set cancelled_on = coalesce(new.joined_on, farm_today())
   where dam_id = new.dam_id
     and season = new.season
     and attempt < new.attempt
     and joining_id is null
     and cancelled_on is null;
  return new;
end $$;


--
-- Name: planned_joining_season(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.planned_joining_season() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare g int;
begin
  if new.planned_on is not null then
    select coalesce(new.gestation_days, d.gestation_days,
                    case when d.species = 'sheep' then 145 else 285 end)
      into g from animal d where d.id = new.dam_id;
    new.season := season_of(new.planned_on + coalesce(g, 285));
  end if;
  return new;
end $$;


--
-- Name: promote_lambs_turned_one(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.promote_lambs_turned_one() RETURNS integer
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare n int;
begin
  insert into animal_status (animal_id, effective_on, life_state, class, reason)
  select a.id,
         greatest((a.dob + interval '1 year')::date, cur.effective_on + 1),
         'alive',
         case when a.sex in ('male','wether') then 'harvest' else 'yearling' end::animal_class_t,
         'Turned one'
    from animal a
    join lateral (
      select effective_on, life_state, class from animal_status
       where animal_id = a.id and effective_on <= current_date
       order by effective_on desc limit 1) cur on true
   where a.species = 'sheep'
     and a.dob is not null
     and (a.dob + interval '1 year')::date <= current_date
     and cur.life_state = 'alive'
     and cur.class = 'lamb'
  on conflict (animal_id, effective_on) do nothing;

  get diagnostics n = row_count;
  return n;
end $$;


--
-- Name: FUNCTION promote_lambs_turned_one(); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.promote_lambs_turned_one() IS 'Nightly (pg_cron): a sheep still classed lamb on its first birthday becomes yearling, or harvest if male or wether. Returns rows written.';


--
-- Name: qty_text(numeric); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.qty_text(p numeric) RETURNS text
    LANGUAGE sql STABLE STRICT
    SET search_path TO 'public'
    AS $$
  select rtrim(rtrim(to_char(p, 'FM999990.00'), '0'), '.')
$$;


--
-- Name: queue_order_mail(uuid, boolean, boolean, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.queue_order_mail(p_order uuid, p_customer boolean, p_notice boolean, p_to text DEFAULT NULL::text) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: receive_stock(date, public.species_t, text, public.animal_class_t, public.sex_t, text[], integer, uuid, uuid, text, text, public.nvd_kind_t, text, text, date, text, boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.receive_stock(p_on date, p_species public.species_t, p_how text DEFAULT 'purchased'::text, p_class public.animal_class_t DEFAULT NULL::public.animal_class_t, p_sex public.sex_t DEFAULT 'unknown'::public.sex_t, p_tags text[] DEFAULT NULL::text[], p_count integer DEFAULT NULL::integer, p_paddock_id uuid DEFAULT NULL::uuid, p_property_id uuid DEFAULT NULL::uuid, p_vendor_name text DEFAULT NULL::text, p_vendor_pic text DEFAULT NULL::text, p_nvd_kind public.nvd_kind_t DEFAULT NULL::public.nvd_kind_t, p_nvd_serial text DEFAULT NULL::text, p_breed text DEFAULT NULL::text, p_born date DEFAULT NULL::date, p_notes text DEFAULT NULL::text, p_ignore_withhold boolean DEFAULT false) RETURNS uuid[]
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $_$
declare
  fid     uuid := current_farm();
  bought  boolean := (p_how = 'purchased');
  tags    text[];
  t       text;
  m       text[];
  n       int;
  dup     text;
  own     property%rowtype;
  pk      paddock%rowtype;
  vendor  uuid;
  vpic    text := nullif(upper(regexp_replace(coalesce(p_vendor_pic, ''), '\s', '', 'g')), '');
  vname   text := nullif(trim(coalesce(p_vendor_name, '')), '');
  nvd     text := nullif(upper(trim(coalesce(p_nvd_serial, ''))), '');
  note    text := nullif(trim(coalesce(p_notes, '')), '');
  cons    uuid;
  eff     date;
  letter  text;
  reason  text;
  ids     uuid[] := '{}';
  one     uuid;
  i       int;
begin
  if fid is null then
    raise exception 'No farm for this session';
  end if;
  if p_on is null then
    raise exception 'It needs a date';
  end if;
  if p_on > farm_today() then
    raise exception 'That date has not happened yet';
  end if;
  if p_how is null or p_how not in ('purchased', 'bred') then
    raise exception 'Bought in, or bred here';
  end if;
  if p_born is not null and p_born > p_on then
    raise exception 'Born after they arrived';
  end if;

  if p_tags is not null then
    foreach t in array p_tags loop
      t := trim(coalesce(t, ''));
      continue when t = '';
      m := regexp_match(t, '^([A-Za-z]{1,2})\s*0*(\d{1,4})$');
      if m is not null then
        t := upper(m[1]) || ' ' || case when length(m[2]) >= 2 then m[2] else '0' || m[2] end;
      else
        t := upper(t);
      end if;
      if t = any(tags) then
        raise exception '% is on the list twice', t;
      end if;
      tags := tags || t;
    end loop;
  end if;

  n := coalesce(array_length(tags, 1), 0);
  if n = 0 then
    if p_count is null or p_count < 1 or p_count > 500 then
      raise exception 'How many: between 1 and 500, or list their tags';
    end if;
    n := p_count;
  elsif n > 500 then
    raise exception 'That is % tags; 500 at a time', n;
  else
    select string_agg(a.stock_code, ', ' order by a.stock_code) into dup
      from animal a
     where a.farm_id = fid and a.species = p_species
       and a.origin <> 'reference' and a.stock_code = any(tags);
    if dup is not null then
      raise exception 'Already on file: %', dup;
    end if;
  end if;

  if p_property_id is not null then
    select * into own from property
     where id = p_property_id and farm_id = fid and is_own;
    if not found then
      raise exception 'That PIC is not one of this farm''s own';
    end if;
  else
    select * into own from property
     where farm_id = fid and is_own
     order by is_primary desc, pic limit 1;
    if not found then
      raise exception 'This farm has no PIC of its own yet';
    end if;
  end if;

  if p_paddock_id is not null then
    select * into pk from paddock where id = p_paddock_id and farm_id = fid;
    if not found then
      raise exception 'No such paddock';
    end if;
    if pk.retired_on is not null then
      raise exception '% is a retired paddock', pk.name;
    end if;
  end if;

  if bought and vpic is not null then
    if vpic !~ '^[A-Z0-9]{8}$' then
      raise exception 'A PIC is eight letters and numbers: %', vpic;
    end if;
    if vpic = own.pic then
      raise exception 'Bought from % and owned by % is the same PIC', vpic, own.pic;
    end if;
    select id into vendor from property where farm_id = fid and pic = vpic;
    if vendor is null then
      insert into property (farm_id, pic, is_own, name)
      values (fid, vpic, false, vname)
      returning id into vendor;
    end if;
  end if;

  if bought then
    begin
      insert into consignment (direction, consigned_on, nvd_kind, nvd_serial,
                               destination_kind, destination, destination_pic,
                               counterparty, head_declared, notes, declared_on)
      values ('in', p_on, p_nvd_kind, nvd, 'property',
              'From ' || coalesce(vname, vpic, 'vendor not recorded'), vpic,
              vname, n, note, p_on)
      returning id into cons;
    exception when unique_violation then
      raise exception 'NVD % is already on another consignment', nvd;
    end;
  end if;

  eff    := case when bought then p_on else coalesce(p_born, p_on) end;
  letter := case when p_born is not null then year_letter(p_born, p_species) end;
  reason := case when bought
                 then concat_ws(' ', 'Bought in',
                                case when coalesce(vname, vpic) is not null
                                     then 'from ' || coalesce(vname, vpic) end,
                                case when nvd is not null then '· NVD ' || nvd end)
                 else 'Bred here' end;

  for i in 1..n loop
    insert into animal (species, origin, sex, dob, breed, stock_code, year_letter,
                        property_id, origin_property_id, purchased_on, purchase_note, notes)
    values (p_species,
            case when bought then 'purchased'::origin_t else 'bred'::origin_t end,
            coalesce(p_sex, 'unknown'), p_born, nullif(trim(coalesce(p_breed, '')), ''),
            case when tags is not null then tags[i] end,
            case when tags is null then letter end,
            own.id,
            case when bought then vendor end,
            case when bought then p_on end,
            case when bought then concat_ws(' · ', case when nvd is not null then 'NVD ' || nvd end, note) end,
            case when not bought then note end)
    returning id into one;

    insert into animal_status (animal_id, effective_on, life_state, class, reason)
    values (one, eff, 'alive', p_class, reason);

    ids := ids || one;
  end loop;

  if cons is not null then
    perform consign_animals(cons, ids);
  end if;

  if p_paddock_id is not null then
    perform move_animals(ids, p_paddock_id, p_on, reason, p_ignore_withhold);
  end if;

  return ids;
end $_$;


--
-- Name: FUNCTION receive_stock(p_on date, p_species public.species_t, p_how text, p_class public.animal_class_t, p_sex public.sex_t, p_tags text[], p_count integer, p_paddock_id uuid, p_property_id uuid, p_vendor_name text, p_vendor_pic text, p_nvd_kind public.nvd_kind_t, p_nvd_serial text, p_breed text, p_born date, p_notes text, p_ignore_withhold boolean); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.receive_stock(p_on date, p_species public.species_t, p_how text, p_class public.animal_class_t, p_sex public.sex_t, p_tags text[], p_count integer, p_paddock_id uuid, p_property_id uuid, p_vendor_name text, p_vendor_pic text, p_nvd_kind public.nvd_kind_t, p_nvd_serial text, p_breed text, p_born date, p_notes text, p_ignore_withhold boolean) IS 'Stock onto the place, bought in or bred here, by tag or head count: inward consignment, animals, status and paddock in one transaction.';


--
-- Name: record_calving(uuid, date, text, boolean, text, public.sex_t); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.record_calving(p_dam_id uuid, p_calved_on date, p_outcome text DEFAULT 'live'::text, p_assisted boolean DEFAULT NULL::boolean, p_notes text DEFAULT NULL::text, p_sex public.sex_t DEFAULT 'unknown'::public.sex_t) RETURNS uuid
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare
  dam   animal%rowtype;
  exp   expected_calving%rowtype;
  stay  paddock_stay%rowtype;
  calf  uuid;
begin
  select * into dam from animal where id = p_dam_id;
  if not found then
    raise exception 'No such animal';
  end if;
  if dam.origin = 'reference' then
    raise exception '% was never on the property', coalesce(dam.stock_code, dam.name, 'That animal');
  end if;
  if p_calved_on is null then
    raise exception 'A calving needs a date';
  end if;
  if p_outcome is null or p_outcome not in ('live', 'stillborn', 'died') then
    raise exception 'Outcome must be live, stillborn or died';
  end if;

  select e.* into exp
    from expected_calving e
   where e.dam_id = dam.id
     and e.resolved_calving_id is null
     and (e.due_on is null or abs(p_calved_on - e.due_on) <= 60)
   order by abs(coalesce(e.due_on, p_calved_on) - p_calved_on)
   limit 1;

  if p_outcome <> 'stillborn' then
    insert into animal (species, origin, sex, dob, year_letter,
                        dam_id, sire_id, property_id)
    values (dam.species, 'bred', coalesce(p_sex, 'unknown'), p_calved_on,
            year_letter(p_calved_on, dam.species), dam.id, exp.sire_id,
            coalesce(dam.property_id,
                     (select id from property where is_primary limit 1)))
    returning id into calf;

    insert into animal_status (animal_id, effective_on, life_state, class, reason)
    values (calf, p_calved_on,
            case when p_outcome = 'died' then 'died'::life_state_t else 'alive'::life_state_t end,
            case when dam.species = 'sheep' then 'lamb'::animal_class_t else 'calf'::animal_class_t end,
            'Born');

    if p_outcome = 'live' then
      select * into stay from paddock_stay
       where animal_id = dam.id and moved_out is null
       order by moved_in desc limit 1;
      if found then
        insert into paddock_stay (animal_id, paddock_id, moved_in, reason)
        values (calf, stay.paddock_id, greatest(p_calved_on, stay.moved_in),
                'Born, with ' || coalesce(dam.stock_code, dam.name, 'its dam'));
      end if;
    end if;
  end if;

  insert into calving (joining_id, dam_id, calved_on, calf_id, assisted, outcome, notes)
  values (exp.joining_id, dam.id, p_calved_on, calf, p_assisted, p_outcome,
          nullif(trim(p_notes), ''));

  return calf;
end $$;


--
-- Name: FUNCTION record_calving(p_dam_id uuid, p_calved_on date, p_outcome text, p_assisted boolean, p_notes text, p_sex public.sex_t); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.record_calving(p_dam_id uuid, p_calved_on date, p_outcome text, p_assisted boolean, p_notes text, p_sex public.sex_t) IS 'Record a calving and, unless stillborn, the calf: in the herd under this year''s letter with no number, in the dam''s paddock, sired per the open joining. Returns the calf id, null if stillborn.';


--
-- Name: record_drop(uuid, date, public.species_t, integer, uuid, public.sex_t, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.record_drop(p_paddock_id uuid, p_on date, p_species public.species_t DEFAULT 'sheep'::public.species_t, p_count integer DEFAULT 1, p_sire_id uuid DEFAULT NULL::uuid, p_sex public.sex_t DEFAULT 'unknown'::public.sex_t, p_outcome text DEFAULT 'live'::text, p_notes text DEFAULT NULL::text) RETURNS uuid[]
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare
  pk        paddock%rowtype;
  sire      animal%rowtype;
  owner_pic uuid;
  ids       uuid[] := '{}';
  one       uuid;
  i         int;
begin
  select * into pk from paddock where id = p_paddock_id;
  if not found then
    raise exception 'No such paddock';
  end if;
  if pk.retired_on is not null then
    raise exception '% is a retired paddock', pk.name;
  end if;
  if p_on is null then
    raise exception 'A birth needs a date';
  end if;
  if p_count is null or p_count < 1 or p_count > 50 then
    raise exception 'How many: between 1 and 50';
  end if;
  if p_outcome is null or p_outcome not in ('live', 'died') then
    raise exception 'Outcome must be live or died';
  end if;
  if p_sire_id is not null then
    select * into sire from animal where id = p_sire_id;
    if not found then
      raise exception 'No such sire';
    end if;
    if sire.sex = 'female' then
      raise exception '% is a female', coalesce(sire.stock_code, sire.name, 'That animal');
    end if;
    if sire.species <> p_species then
      raise exception '% is not a % sire', coalesce(sire.stock_code, sire.name, 'That animal'), p_species;
    end if;
  end if;

  select a.property_id into owner_pic
    from v_animal_current a
   where a.paddock_id = pk.id
     and a.species = p_species
     and (a.life_state is null or a.life_state = 'alive')
     and a.property_id is not null
   group by a.property_id
   order by count(*) desc
   limit 1;
  if owner_pic is null then
    select id into owner_pic from property where is_primary limit 1;
  end if;
  if owner_pic is null then
    select id into owner_pic from property order by pic limit 1;
  end if;

  for i in 1..p_count loop
    insert into animal (species, origin, sex, dob, year_letter, sire_id, property_id, notes)
    values (p_species, 'bred', coalesce(p_sex, 'unknown'), p_on, year_letter(p_on, p_species),
            p_sire_id, owner_pic, nullif(trim(p_notes), ''))
    returning id into one;

    insert into animal_status (animal_id, effective_on, life_state, class, reason)
    values (one, p_on,
            case when p_outcome = 'died' then 'died'::life_state_t else 'alive'::life_state_t end,
            case when p_species = 'sheep' then 'lamb'::animal_class_t else 'calf'::animal_class_t end,
            case when p_species = 'sheep' then 'Born, ewe not known' else 'Born, cow not known' end);

    if p_outcome = 'live' then
      insert into paddock_stay (animal_id, paddock_id, moved_in, reason)
      values (one, pk.id, p_on, 'Born there');
    end if;

    ids := ids || one;
  end loop;

  return ids;
end $$;


--
-- Name: FUNCTION record_drop(p_paddock_id uuid, p_on date, p_species public.species_t, p_count integer, p_sire_id uuid, p_sex public.sex_t, p_outcome text, p_notes text); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.record_drop(p_paddock_id uuid, p_on date, p_species public.species_t, p_count integer, p_sire_id uuid, p_sex public.sex_t, p_outcome text, p_notes text) IS 'Young seen in a paddock with the dam not known: one animal each, this year''s letter and no number, classed lamb or calf, in that paddock, sired as given. Returns their ids.';


--
-- Name: record_spray(date, jsonb, jsonb, text, numeric, text, text, numeric, text, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.record_spray(p_applied_on date, p_paddocks jsonb, p_products jsonb DEFAULT '[]'::jsonb, p_crop_treated text DEFAULT NULL::text, p_water_rate_l_ha numeric DEFAULT NULL::numeric, p_method text DEFAULT NULL::text, p_wind_direction text DEFAULT NULL::text, p_wind_speed_kmh numeric DEFAULT NULL::numeric, p_applied_by text DEFAULT NULL::text, p_applied_by_contact text DEFAULT NULL::text, p_notes text DEFAULT NULL::text) RETURNS uuid
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare
  ev uuid;
  n  int;
begin
  if p_paddocks is null or jsonb_array_length(p_paddocks) = 0 then
    raise exception 'A spray record must name at least one paddock.'
      using errcode = 'BF002';
  end if;

  insert into spray_event (applied_on, crop_treated, water_rate_l_ha, method,
                           wind_direction, wind_speed_kmh,
                           applied_by, applied_by_contact, notes)
  values (p_applied_on, p_crop_treated, p_water_rate_l_ha, p_method,
          p_wind_direction, p_wind_speed_kmh,
          p_applied_by, p_applied_by_contact, p_notes)
  returning id into ev;

  -- An area not given falls back to the paddock's mapped hectares,
  -- which is the whole-paddock case and the common one. Nothing is
  -- invented: if the paddock has no boundary yet it stays null and
  -- the report says so.
  insert into spray_paddock (spray_event_id, paddock_id, area_ha, location_note)
  select ev, x.paddock_id, coalesce(x.area_ha, p.area_ha), x.location_note
    from jsonb_to_recordset(p_paddocks)
           as x(paddock_id uuid, area_ha numeric, location_note text)
    join paddock p on p.id = x.paddock_id
  on conflict (spray_event_id, paddock_id) do nothing;

  get diagnostics n = row_count;

  -- The join above silently writes nothing for an id that is not a
  -- paddock, so the length check at the top can pass and still leave
  -- the pass covering nowhere. Count what actually landed. Raising
  -- rolls the whole function back, event included.
  if n = 0 then
    raise exception 'None of those paddocks exist.'
      using errcode = 'BF002';
  end if;

  if coalesce(jsonb_array_length(p_products), 0) > 0 then
    insert into spray_product (spray_event_id, product_name, active_ingredient,
                               chemical_rate, batch_number, graze_withhold_days,
                               harvest_withhold_days, esi_days, notes)
    select ev, y.product_name, y.active_ingredient, y.chemical_rate, y.batch_number,
           y.graze_withhold_days, y.harvest_withhold_days, y.esi_days, y.notes
      from jsonb_to_recordset(p_products)
             as y(product_name text, active_ingredient text, chemical_rate text,
                  batch_number text, graze_withhold_days int,
                  harvest_withhold_days int, esi_days int, notes text)
     where coalesce(trim(y.product_name), '') <> '';
  end if;

  return ev;
end $$;


--
-- Name: FUNCTION record_spray(p_applied_on date, p_paddocks jsonb, p_products jsonb, p_crop_treated text, p_water_rate_l_ha numeric, p_method text, p_wind_direction text, p_wind_speed_kmh numeric, p_applied_by text, p_applied_by_contact text, p_notes text); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.record_spray(p_applied_on date, p_paddocks jsonb, p_products jsonb, p_crop_treated text, p_water_rate_l_ha numeric, p_method text, p_wind_direction text, p_wind_speed_kmh numeric, p_applied_by text, p_applied_by_contact text, p_notes text) IS 'Write one spray pass, its paddocks and its products in a single transaction.';


--
-- Name: refresh_expectation(uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.refresh_expectation(p_dam uuid, p_season text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare best joining%rowtype;
begin
  if exists (select 1 from expected_calving
              where dam_id = p_dam and season = p_season
                and resolved_calving_id is not null) then
    delete from expected_calving
     where dam_id = p_dam and season = p_season and resolved_calving_id is null;
    return;
  end if;

  select j.* into best
    from joining j
   where j.dam_id = p_dam and j.season = p_season
     and j.due_on is not null
     and j.outcome not in ('empty','aborted','lost','calved','closed')
   order by (j.outcome = 'in_calf') desc,
            j.attempt desc,
            j.joined_on desc nulls last
   limit 1;

  delete from expected_calving
   where dam_id = p_dam and season = p_season and resolved_calving_id is null
     and (best.id is null or joining_id is distinct from best.id);

  if best.id is not null then
    insert into expected_calving (joining_id, dam_id, sire_id, season, cycle, due_on)
    values (best.id, best.dam_id, best.sire_id, best.season, best.cycle, best.due_on)
    on conflict (joining_id) do update
       set dam_id  = excluded.dam_id,
           sire_id = excluded.sire_id,
           season  = excluded.season,
           cycle   = excluded.cycle,
           due_on  = excluded.due_on;
  end if;
end $$;


--
-- Name: register_interest(text, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.register_interest(p_farm text, p jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $_$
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
end $_$;


--
-- Name: resolve_expected_calving(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.resolve_expected_calving() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare target uuid;
begin
  select e.id into target
    from expected_calving e
   where e.resolved_calving_id is null
     and (
       (new.joining_id is not null and e.joining_id = new.joining_id)
       or (new.joining_id is null
           and e.dam_id = new.dam_id
           and e.due_on is not null
           and abs(new.calved_on - e.due_on) <= 60)
     )
   order by abs(coalesce(e.due_on, new.calved_on) - new.calved_on)
   limit 1;

  if target is not null then
    update expected_calving set resolved_calving_id = new.id where id = target;
  end if;
  return new;
end $$;


--
-- Name: rich_line(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.rich_line(p text) RETURNS text
    LANGUAGE sql IMMUTABLE
    SET search_path TO 'public'
    AS $$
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


--
-- Name: rls_auto_enable(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.rls_auto_enable() RETURNS event_trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog'
    AS $$
DECLARE
  cmd record;
BEGIN
  FOR cmd IN
    SELECT *
    FROM pg_event_trigger_ddl_commands()
    WHERE command_tag IN ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
      AND object_type IN ('table','partitioned table')
  LOOP
     IF cmd.schema_name IS NOT NULL AND cmd.schema_name IN ('public') AND cmd.schema_name NOT IN ('pg_catalog','information_schema') AND cmd.schema_name NOT LIKE 'pg_toast%' AND cmd.schema_name NOT LIKE 'pg_temp%' THEN
      BEGIN
        EXECUTE format('alter table if exists %s enable row level security', cmd.object_identity);
        RAISE LOG 'rls_auto_enable: enabled RLS on %', cmd.object_identity;
      EXCEPTION
        WHEN OTHERS THEN
          RAISE LOG 'rls_auto_enable: failed to enable RLS on %', cmd.object_identity;
      END;
     ELSE
        RAISE LOG 'rls_auto_enable: skip % (either system schema or not in enforced list: %.)', cmd.object_identity, cmd.schema_name;
     END IF;
  END LOOP;
END;
$$;


--
-- Name: save_order(jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.save_order(p jsonb) RETURNS uuid
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare
  r    customer_order;
  l    order_line;
  ln   jsonb;
  keep uuid[] := '{}';
  n    int := 0;
begin
  if jsonb_typeof(p -> 'lines') is distinct from 'array' or jsonb_array_length(p -> 'lines') = 0 then
    raise exception 'An order needs at least one line';
  end if;
  r := jsonb_populate_record(null::customer_order, blank_to_null(p - 'lines'));
  if r.customer_id is null then
    raise exception 'An order needs a customer';
  end if;

  if r.id is null then
    insert into customer_order (
      customer_id, harvest_id, placed_on, source, status, fulfilment,
      ship_name, ship_phone, ship_alt_phone, ship_street, ship_suburb, ship_state, ship_postcode,
      ship_type, ship_instructions, deliver_on, delivery_fee_cents,
      carrier, carrier_ref, carrier_no, tracking_url, customer_note, note)
    values (
      r.customer_id, r.harvest_id, coalesce(r.placed_on, farm_today()), coalesce(r.source, 'manual'),
      coalesce(r.status, 'new'), coalesce(r.fulfilment, 'pickup_butcher'),
      r.ship_name, r.ship_phone, r.ship_alt_phone, r.ship_street, r.ship_suburb, r.ship_state, r.ship_postcode,
      coalesce(r.ship_type, 'Residential'), r.ship_instructions, r.deliver_on, coalesce(r.delivery_fee_cents, 0),
      r.carrier, r.carrier_ref, r.carrier_no, r.tracking_url, r.customer_note, r.note)
    returning id into r.id;
  else
    update customer_order set
      customer_id = r.customer_id, harvest_id = r.harvest_id,
      placed_on = coalesce(r.placed_on, placed_on), source = coalesce(r.source, source),
      status = coalesce(r.status, status), fulfilment = coalesce(r.fulfilment, fulfilment),
      ship_name = r.ship_name, ship_phone = r.ship_phone, ship_alt_phone = r.ship_alt_phone,
      ship_street = r.ship_street, ship_suburb = r.ship_suburb, ship_state = r.ship_state,
      ship_postcode = r.ship_postcode, ship_type = coalesce(r.ship_type, ship_type),
      ship_instructions = r.ship_instructions, deliver_on = r.deliver_on,
      delivery_fee_cents = coalesce(r.delivery_fee_cents, 0),
      carrier = r.carrier, carrier_ref = r.carrier_ref, carrier_no = r.carrier_no,
      tracking_url = r.tracking_url, customer_note = r.customer_note, note = r.note
    where id = r.id;
    if not found then
      raise exception 'No such order on this farm';
    end if;
  end if;

  for ln in select * from jsonb_array_elements(p -> 'lines') loop
    n := n + 1;
    l := jsonb_populate_record(null::order_line, blank_to_null(ln));
    if coalesce(l.description, '') = '' then
      raise exception 'Line % has no description', n;
    end if;
    if l.id is null then
      insert into order_line (
        order_id, product_option_id, description, qty, size_kg, actual_kg, unit_cents,
        discount_cents, gst_rate, cartons, for_butcher, cut_sheet, answers, butcher_note, packed, sort)
      values (
        r.id, l.product_option_id, l.description, coalesce(l.qty, 1), l.size_kg, l.actual_kg,
        coalesce(l.unit_cents, 0), coalesce(l.discount_cents, 0), coalesce(l.gst_rate, 0),
        coalesce(l.cartons, 1), coalesce(l.for_butcher, true),
        case when jsonb_typeof(l.cut_sheet) = 'object' then l.cut_sheet end,
        case when jsonb_typeof(l.answers) = 'object' then l.answers end,
        l.butcher_note, coalesce(l.packed, false), n)
      returning id into l.id;
    else
      update order_line set
        product_option_id = l.product_option_id, description = l.description,
        qty = coalesce(l.qty, 1), size_kg = l.size_kg, actual_kg = l.actual_kg,
        unit_cents = coalesce(l.unit_cents, 0), discount_cents = coalesce(l.discount_cents, 0),
        gst_rate = coalesce(l.gst_rate, 0), cartons = coalesce(l.cartons, 1),
        for_butcher = coalesce(l.for_butcher, true),
        cut_sheet = case when jsonb_typeof(l.cut_sheet) = 'object' then l.cut_sheet end,
        answers = case when jsonb_typeof(l.answers) = 'object' then l.answers end,
        butcher_note = l.butcher_note, packed = coalesce(l.packed, false), sort = n
      where id = l.id and order_id = r.id;
      if not found then
        raise exception 'Line % is not on this order', n;
      end if;
    end if;
    keep := keep || l.id;
  end loop;

  delete from order_line where order_id = r.id and id <> all (keep);
  return r.id;
end $$;


--
-- Name: season_of(date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.season_of(d date) RETURNS text
    LANGUAGE sql IMMUTABLE
    SET search_path TO 'public'
    AS $$
  select case when d is null then null
              when extract(month from d) >= 7
                then extract(year from d)::int || '-' || (extract(year from d)::int + 1)
              else (extract(year from d)::int - 1) || '-' || extract(year from d)::int end
$$;


--
-- Name: FUNCTION season_of(d date); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.season_of(d date) IS 'The season a birth on this date falls in: the July–June financial year, as 2027-2028.';


--
-- Name: set_animal_status(uuid[], public.life_state_t, public.animal_class_t, date, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.set_animal_status(p_animal_ids uuid[], p_life_state public.life_state_t DEFAULT NULL::public.life_state_t, p_class public.animal_class_t DEFAULT NULL::public.animal_class_t, p_on date DEFAULT CURRENT_DATE, p_reason text DEFAULT NULL::text) RETURNS integer
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare n int;
begin
  if p_life_state is null and p_class is null then
    raise exception 'Nothing to change';
  end if;

  insert into animal_status (animal_id, effective_on, life_state, class, reason)
  select a.id, p_on,
         coalesce(p_life_state, prev.life_state, 'alive'),
         coalesce(p_class, prev.class),
         p_reason
    from unnest(p_animal_ids) as a(id)
    left join lateral (
      select life_state, class from animal_status
       where animal_id = a.id and effective_on <= p_on
       order by effective_on desc limit 1) prev on true
  on conflict (animal_id, effective_on) do update
     set life_state = excluded.life_state,
         class      = excluded.class,
         reason     = coalesce(excluded.reason, animal_status.reason);

  get diagnostics n = row_count;

  -- Out of the herd is out of the paddock. Dated the same day, so the
  -- grazing history reads correctly rather than showing her there
  -- until somebody happened to notice.
  if p_life_state is not null and p_life_state <> 'alive' then
    update paddock_stay
       set moved_out = p_on
     where animal_id = any(p_animal_ids)
       and moved_out is null;
  end if;

  return n;
end $$;


--
-- Name: sheet_marks_on(jsonb, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sheet_marks_on(p_sheet jsonb, p_marks jsonb) RETURNS jsonb
    LANGUAGE sql IMMUTABLE
    SET search_path TO 'public'
    AS $$
  with cols as (
         select array(select jsonb_array_elements_text(
                  case when jsonb_typeof(p_sheet -> 'columns') = 'array'
                       then p_sheet -> 'columns' else '[]'::jsonb end)) as c),
       j as (
         select e.value as v, rk.i,
                (select coalesce(jsonb_object_agg(s.key, s.value) filter (where s.key = any (cols.c)), '{}'::jsonb)
                   from jsonb_each(case when jsonb_typeof(e.value -> 'set') = 'object'
                                        then e.value -> 'set' else '{}'::jsonb end) s) as kept,
                (select coalesce(jsonb_object_agg(s.key, s.value) filter (where s.key <> all (cols.c)), '{}'::jsonb)
                   from jsonb_each(case when jsonb_typeof(e.value -> 'set') = 'object'
                                        then e.value -> 'set' else '{}'::jsonb end) s) as gone
           from jsonb_each(case when jsonb_typeof(p_marks) = 'object' then p_marks else '{}'::jsonb end) e
           left join sheet_row_keys(p_sheet) rk on rk.key = e.key
          cross join cols)
  select jsonb_build_object(
    'rows', coalesce((select jsonb_object_agg(j.i::text, (j.v - 'set' - 'row') || jsonb_build_object('set', j.kept))
                        from j
                       where j.i is not null and (j.v ? 'off' or j.kept <> '{}'::jsonb)), '{}'::jsonb),
    'lost', coalesce((select jsonb_agg(x.v)
                        from (select j.v - 'by' - 'at' as v from j where j.i is null
                              union all
                              select jsonb_build_object('row', j.v ->> 'row', 'set', j.gone)
                                from j where j.i is not null and j.gone <> '{}'::jsonb) x), '[]'::jsonb));
$$;


--
-- Name: sheet_row_keys(jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sheet_row_keys(p_sheet jsonb) RETURNS TABLE(i integer, name text, key text)
    LANGUAGE sql IMMUTABLE
    SET search_path TO 'public'
    AS $$
  select (r.ord - 1)::int,
         r.v ->> 0,
         row_number() over (partition by k.t order by r.ord) || '|' || k.t
    from jsonb_array_elements(case when jsonb_typeof(p_sheet -> 'rows') = 'array'
                                   then p_sheet -> 'rows' else '[]'::jsonb end) with ordinality as r(v, ord)
   cross join lateral (
     select lower(regexp_replace(btrim(coalesce(case when jsonb_typeof(r.v) = 'array' then r.v ->> 0 end, '')),
                                 '\s+', ' ', 'g')) as t) k
$$;


--
-- Name: shop_front(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.shop_front(p_farm text) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: split_paddock(uuid, jsonb, integer, date); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.split_paddock(p_parent uuid, p_children jsonb, p_stock_to_index integer DEFAULT 0, p_on date DEFAULT CURRENT_DATE) RETURNS SETOF uuid
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare
  c          jsonb;
  new_id     uuid;
  ids        uuid[] := '{}';
  parent_prop uuid;
  movers     uuid[];
begin
  if jsonb_array_length(p_children) < 2 then
    raise exception 'A split needs at least two new paddocks';
  end if;

  select property_id into parent_prop from paddock where id = p_parent;
  if not found then raise exception 'Parent paddock not found'; end if;

  -- Retire the parent first so its name is free for reuse.
  update paddock set retired_on = p_on,
         retired_reason = coalesce(retired_reason, 'Subdivided')
   where id = p_parent and retired_on is null;

  for c in select * from jsonb_array_elements(p_children) loop
    insert into paddock (property_id, name, code, colour, geometry, area_ha, notes)
    values (parent_prop, c->>'name', c->>'code',
            coalesce(c->>'colour', '#4F7A1F'), c->'geometry',
            (c->>'area_ha')::numeric, c->>'notes')
    returning id into new_id;

    insert into paddock_lineage (parent_id, child_id, change, changed_on)
    values (p_parent, new_id, 'split', p_on);

    ids := ids || new_id;
  end loop;

  -- Carry any stock currently in the parent into the nominated child.
  if p_stock_to_index is not null and p_stock_to_index < array_length(ids,1) then
    select array_agg(animal_id) into movers
      from paddock_stay where paddock_id = p_parent and moved_out is null;
    if movers is not null then
      perform move_animals(movers, ids[p_stock_to_index + 1], p_on, 'Paddock subdivided');
    end if;
  end if;

  return query select unnest(ids);
end $$;


--
-- Name: sync_expected_calving(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sync_expected_calving() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  if tg_op = 'UPDATE' and (old.dam_id, old.season) is distinct from (new.dam_id, new.season) then
    perform refresh_expectation(old.dam_id, old.season);
  end if;
  perform refresh_expectation(new.dam_id, new.season);
  return new;
end $$;


--
-- Name: sync_expected_calving_del(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.sync_expected_calving_del() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
begin
  perform refresh_expectation(old.dam_id, old.season);
  return old;
end $$;


--
-- Name: unsubscribe(text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.unsubscribe(p_token text, p_campaign text DEFAULT NULL::text) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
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


--
-- Name: year_letter(date, public.species_t); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.year_letter(p_on date, p_species public.species_t DEFAULT 'cattle'::public.species_t) RETURNS text
    LANGUAGE sql STABLE
    SET search_path TO 'public'
    AS $_$
  with cycle as (
    select case when p_species = 'sheep'
      then (array['BK','W','O','G','P','Y','R','BU'])
             [((((extract(year from p_on)::int - 2024) % 8) + 8) % 8) + 1]
      else substr('ABCDEFGHJKLMNPQRSTUVWXYZ',
                  ((((extract(year from p_on)::int - 2005) % 24) + 24) % 24) + 1, 1)
      end as letter)
  select coalesce(
    (select a.year_letter
       from animal a, cycle
      where a.dob is not null
        and extract(year from a.dob) = extract(year from p_on)
        and p_species = 'cattle'
        and a.species = p_species
        and a.origin <> 'reference'
        and a.stock_code is not null
        and a.year_letter ~ '^[A-Z]$'
      group by a.year_letter, cycle.letter
      order by count(*) desc, (a.year_letter = cycle.letter) desc, a.year_letter
      limit 1),
    (select letter from cycle))
$_$;


--
-- Name: FUNCTION year_letter(p_on date, p_species public.species_t); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.year_letter(p_on date, p_species public.species_t) IS 'The stock-code year letter for a date and species. Cattle: what tagged cattle born that year already carry, else the NLIS letter cycle (no I or O; 2005 = A). Sheep: the tag colour, BK W O G P Y R BU from 2024, always.';


--
-- Name: ai_semen; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ai_semen (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    sire_id uuid,
    sire_name text NOT NULL,
    breed text,
    straw_code text,
    batch_code text,
    tank text,
    supplier text,
    collected_on date,
    straws_in integer,
    notes text,
    retired_on date,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    created_by uuid,
    location smallint,
    marking text,
    horn_status text,
    price_per_straw numeric(8,2),
    cost_inc_gst numeric(10,2),
    mark_colour text,
    straw_desc text,
    straw_size text,
    goblet text,
    farm_id uuid DEFAULT public.current_farm() NOT NULL,
    CONSTRAINT ai_semen_location_check CHECK (((location >= 1) AND (location <= 6))),
    CONSTRAINT ai_semen_straw_size_check CHECK ((straw_size = ANY (ARRAY['mini'::text, 'maxi'::text]))),
    CONSTRAINT ai_semen_straws_in_check CHECK ((straws_in >= 0))
);


--
-- Name: TABLE ai_semen; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.ai_semen IS 'Straws on hand. Count remaining is derived from joinings, never stored.';


--
-- Name: COLUMN ai_semen.tank; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.ai_semen.tank IS 'Which flask. Two on the place.';


--
-- Name: COLUMN ai_semen.straws_in; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.ai_semen.straws_in IS 'What was delivered. Not the count on hand — that is the sum of the ledger.';


--
-- Name: COLUMN ai_semen.location; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.ai_semen.location IS 'Canister position 1-6. A location holds straws from many bulls.';


--
-- Name: COLUMN ai_semen.marking; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.ai_semen.marking IS 'Column B verbatim. The source for the four fields below.';


--
-- Name: COLUMN ai_semen.mark_colour; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.ai_semen.mark_colour IS 'Cane marker — Yellow, Green, No Mrk.';


--
-- Name: COLUMN ai_semen.straw_desc; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.ai_semen.straw_desc IS 'The straw as described — white strws, red straws, White strw-green crimp top.';


--
-- Name: COLUMN ai_semen.straw_size; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.ai_semen.straw_size IS 'mini or maxi.';


--
-- Name: COLUMN ai_semen.goblet; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.ai_semen.goblet IS 'Goblet it sits in — red goblett, Orange Gob.';


--
-- Name: animal; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.animal (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    stock_code text,
    year_letter text,
    herd_number integer,
    name text,
    nlis_tag text,
    origin public.origin_t DEFAULT 'bred'::public.origin_t NOT NULL,
    sex public.sex_t DEFAULT 'unknown'::public.sex_t NOT NULL,
    dob date,
    breed text,
    grade text,
    coat_colour text,
    marking_code text,
    heritage_id uuid,
    property_id uuid,
    origin_property_id uuid,
    purchased_on date,
    purchase_note text,
    sire_id uuid,
    dam_id uuid,
    birth_weight_kg numeric(6,2),
    weaned_on date,
    notes text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    recorded_by uuid DEFAULT auth.uid(),
    gestation_days smallint,
    species public.species_t DEFAULT 'cattle'::public.species_t NOT NULL,
    farm_id uuid DEFAULT public.current_farm() NOT NULL,
    horn text,
    born_as smallint,
    sg_id text,
    CONSTRAINT animal_born_as_ck CHECK (((born_as >= 1) AND (born_as <= 5))),
    CONSTRAINT animal_gestation_days_check CHECK (((gestation_days >= 130) AND (gestation_days <= 310))),
    CONSTRAINT animal_horn_ck CHECK ((horn = ANY (ARRAY['P'::text, 'H'::text, 'PP'::text, 'PH'::text, 'HH'::text]))),
    CONSTRAINT animal_pic_required_ck CHECK (((origin = 'reference'::public.origin_t) OR (property_id IS NOT NULL))),
    CONSTRAINT animal_sg_id_ck CHECK ((sg_id ~ '^[0-9A-Z]{16}$'::text))
);


--
-- Name: COLUMN animal.property_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.animal.property_id IS 'The PIC this animal is registered to — whose it is, for NVD, NLIS and tax. Not where it grazes.';


--
-- Name: COLUMN animal.gestation_days; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.animal.gestation_days IS 'This dam''s own gestation length where it is known to differ from the species default (cattle 285, sheep 145). 130 to 310.';


--
-- Name: COLUMN animal.species; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.animal.species IS 'Everything on the books so far is cattle, so that is the default. Set explicitly on import.';


--
-- Name: COLUMN animal.horn; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.animal.horn IS 'P or H as seen; PP, PH or HH as tested. A P was never tested and may be PH.';


--
-- Name: COLUMN animal.born_as; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.animal.born_as IS 'How many were born with this one, itself included: 1 single, 2 twin, 3 triplet. Null when not known.';


--
-- Name: COLUMN animal.sg_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.animal.sg_id IS 'Sheep Genetics ID: flock (6), drop year (4), tag (6). Filled from the farm''s flock number and the tag; an ASBV import overwrites it with the one Sheep Genetics sent.';


--
-- Name: animal_status; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.animal_status (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    animal_id uuid NOT NULL,
    effective_on date NOT NULL,
    life_state public.life_state_t NOT NULL,
    class public.animal_class_t,
    reason text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    recorded_by uuid DEFAULT auth.uid(),
    farm_id uuid NOT NULL
);


--
-- Name: COLUMN animal_status.effective_on; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.animal_status.effective_on IS 'The day the change took effect, not the day it was typed. For a sale or a death this is the date the animal left.';


--
-- Name: asbv; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.asbv (
    farm_id uuid NOT NULL,
    run_id uuid NOT NULL,
    animal_id uuid NOT NULL,
    trait text NOT NULL,
    value numeric(9,3) NOT NULL,
    accuracy smallint,
    CONSTRAINT asbv_accuracy_check CHECK (((accuracy >= 0) AND (accuracy <= 100))),
    CONSTRAINT asbv_trait_ck CHECK ((trait ~ '^[A-Za-z0-9+_-]{1,16}$'::text))
);


--
-- Name: TABLE asbv; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.asbv IS 'An Australian Sheep Breeding Value: one trait of one animal in one run. Accuracy is the percent Sheep Genetics gives with it.';


--
-- Name: asbv_run; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.asbv_run (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    farm_id uuid DEFAULT public.current_farm() NOT NULL,
    analysis_on date NOT NULL,
    source text DEFAULT 'MERINOSELECT'::text NOT NULL,
    file_name text,
    rows_in integer DEFAULT 0 NOT NULL,
    matched integer DEFAULT 0 NOT NULL,
    imported_by uuid DEFAULT auth.uid(),
    imported_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: TABLE asbv_run; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.asbv_run IS 'One Sheep Genetics analysis run as loaded from its export. Delete it and its values go with it.';


--
-- Name: calving; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.calving (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    joining_id uuid,
    dam_id uuid NOT NULL,
    calved_on date NOT NULL,
    calf_id uuid,
    assisted boolean,
    outcome text,
    notes text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    recorded_by uuid DEFAULT auth.uid(),
    farm_id uuid NOT NULL
);


--
-- Name: campaign; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.campaign (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    farm_id uuid DEFAULT public.current_farm() NOT NULL,
    subject text NOT NULL,
    preview text,
    heading text,
    lead text,
    photo_url text,
    body text DEFAULT ''::text NOT NULL,
    button_label text,
    button_url text,
    status text DEFAULT 'draft'::text NOT NULL,
    sent_at timestamp with time zone,
    sent_by uuid,
    recipients integer,
    recorded_by uuid DEFAULT auth.uid(),
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT campaign_button_ck CHECK (((button_url IS NULL) OR (button_url ~ '^(https://|mailto:)[^\s<>"]+$'::text))),
    CONSTRAINT campaign_photo_ck CHECK (((photo_url IS NULL) OR (photo_url ~ '^https://[^\s<>"]+$'::text))),
    CONSTRAINT campaign_status_check CHECK ((status = ANY (ARRAY['draft'::text, 'sent'::text]))),
    CONSTRAINT campaign_subject_ck CHECK ((btrim(subject) <> ''::text))
);


--
-- Name: TABLE campaign; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.campaign IS 'An email to the mailing list: its parts as typed. Sent once by campaign_send(), which queues one row in mail per subscriber.';


--
-- Name: consignment; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.consignment (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    direction public.consign_dir_t DEFAULT 'out'::public.consign_dir_t NOT NULL,
    consigned_on date DEFAULT CURRENT_DATE NOT NULL,
    nvd_kind public.nvd_kind_t,
    nvd_serial text,
    waybill_no text,
    nlis_upload_id text,
    nlis_sent_on date,
    destination_kind public.destination_t,
    destination text,
    destination_pic text,
    counterparty text,
    carrier text,
    vehicle_rego text,
    head_declared integer,
    notes text,
    q_owned_since_birth boolean,
    q_ram_fed boolean,
    q_byproduct_fed boolean,
    q_within_whp boolean,
    q_hgp_treated boolean,
    q_chemical_risk boolean,
    q_movement_restriction boolean,
    declared_by text,
    declared_on date,
    recorded_by uuid DEFAULT auth.uid(),
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    farm_id uuid DEFAULT public.current_farm() NOT NULL
);


--
-- Name: consignment_animal; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.consignment_animal (
    consignment_id uuid NOT NULL,
    animal_id uuid NOT NULL,
    lot text,
    sale_weight_kg numeric(7,2),
    carcass_weight_kg numeric(7,2),
    price_per_kg numeric(8,3),
    amount_ex_gst numeric(12,2),
    gst numeric(12,2),
    fees numeric(12,2),
    farm_id uuid NOT NULL
);


--
-- Name: cryo_txn; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.cryo_txn (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    ai_semen_id uuid,
    embryo_id uuid,
    kind public.cryo_kind_t NOT NULL,
    qty numeric(6,2) NOT NULL,
    on_date date NOT NULL,
    female_id uuid,
    female_ref text,
    joining_id uuid,
    counterparty text,
    outcome text,
    confidence numeric(3,2),
    notes text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    created_by uuid DEFAULT auth.uid(),
    farm_id uuid NOT NULL,
    CONSTRAINT cryo_txn_confidence_check CHECK (((confidence >= (0)::numeric) AND (confidence <= (1)::numeric))),
    CONSTRAINT cryo_txn_one_subject_ck CHECK (((ai_semen_id IS NOT NULL) <> (embryo_id IS NOT NULL))),
    CONSTRAINT cryo_txn_sign_ck CHECK ((((kind = ANY (ARRAY['received'::public.cryo_kind_t, 'returned'::public.cryo_kind_t])) AND (qty > (0)::numeric)) OR ((kind = ANY (ARRAY['used'::public.cryo_kind_t, 'discarded'::public.cryo_kind_t, 'sent_out'::public.cryo_kind_t])) AND (qty < (0)::numeric)) OR ((kind = 'stocktake'::public.cryo_kind_t) AND (qty <> (0)::numeric))))
);


--
-- Name: COLUMN cryo_txn.qty; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.cryo_txn.qty IS 'Signed. Received and returned add, used, discarded and sent_out take away, a stocktake corrects either way.';


--
-- Name: COLUMN cryo_txn.female_ref; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.cryo_txn.female_ref IS 'The female as written on the sheet. Kept even once female_id is filled in — it is what the record actually said.';


--
-- Name: customer; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.customer (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    farm_id uuid DEFAULT public.current_farm() NOT NULL,
    name text NOT NULL,
    company text,
    email text,
    phone text,
    alt_phone text,
    street text,
    suburb text,
    state text,
    postcode text,
    country text DEFAULT 'Australia'::text NOT NULL,
    abn text,
    note text,
    source text DEFAULT 'manual'::text NOT NULL,
    recorded_by uuid DEFAULT auth.uid(),
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    delivery_name text,
    delivery_phone text,
    delivery_street text,
    delivery_suburb text,
    delivery_state text,
    delivery_postcode text,
    delivery_type text,
    CONSTRAINT customer_delivery_type_check CHECK ((delivery_type = ANY (ARRAY['Residential'::text, 'Business'::text]))),
    CONSTRAINT customer_source_check CHECK ((source = ANY (ARRAY['manual'::text, 'web'::text, 'import'::text])))
);


--
-- Name: COLUMN customer.delivery_street; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.customer.delivery_street IS 'Where this customer''s deliveries go, when not to their own address. With no street there is no delivery address (87).';


--
-- Name: COLUMN customer.delivery_type; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.customer.delivery_type IS 'Whether this customer''s deliveries are to a home or a business, as the carrier prices them. Blank is a home (91).';


--
-- Name: customer_order; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.customer_order (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    farm_id uuid DEFAULT public.current_farm() NOT NULL,
    order_no integer NOT NULL,
    customer_id uuid NOT NULL,
    harvest_id uuid,
    placed_on date DEFAULT public.farm_today() NOT NULL,
    source text DEFAULT 'manual'::text NOT NULL,
    status text DEFAULT 'new'::text NOT NULL,
    fulfilment text DEFAULT 'pickup_butcher'::text NOT NULL,
    ship_name text,
    ship_phone text,
    ship_alt_phone text,
    ship_street text,
    ship_suburb text,
    ship_state text,
    ship_postcode text,
    ship_type text DEFAULT 'Residential'::text NOT NULL,
    ship_instructions text,
    deliver_on date,
    delivery_fee_cents integer DEFAULT 0 NOT NULL,
    carrier text,
    carrier_ref text,
    carrier_no text,
    tracking_url text,
    customer_note text,
    note text,
    recorded_by uuid DEFAULT auth.uid(),
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT customer_order_delivery_fee_cents_check CHECK ((delivery_fee_cents >= 0)),
    CONSTRAINT customer_order_fulfilment_check CHECK ((fulfilment = ANY (ARRAY['pickup_farm'::text, 'pickup_butcher'::text, 'delivery'::text]))),
    CONSTRAINT customer_order_ship_type_check CHECK ((ship_type = ANY (ARRAY['Residential'::text, 'Business'::text]))),
    CONSTRAINT customer_order_source_check CHECK ((source = ANY (ARRAY['manual'::text, 'web'::text, 'import'::text]))),
    CONSTRAINT customer_order_status_check CHECK ((status = ANY (ARRAY['new'::text, 'confirmed'::text, 'packed'::text, 'out_for_delivery'::text, 'complete'::text, 'cancelled'::text])))
);


--
-- Name: COLUMN customer_order.status; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.customer_order.status IS 'new: arrived, not yet looked at. confirmed: accepted. packed: weighed and boxed. out_for_delivery: with the carrier (97). complete: collected or delivered. An invoice asks for everything owing once its order is out_for_delivery or complete (89, 97). Whether it is paid is not a status — see v_order.due_cents.';


--
-- Name: COLUMN customer_order.fulfilment; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.customer_order.fulfilment IS 'pickup_farm: collected from us. pickup_butcher: collected from the butcher''s shop. delivery: sent by carrier.';


--
-- Name: delivery_rate; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.delivery_rate (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    farm_id uuid DEFAULT public.current_farm() NOT NULL,
    zone text NOT NULL,
    home_cents integer,
    business_cents integer,
    extra_carton_cents integer,
    interstate_carton_cents integer,
    note text,
    CONSTRAINT delivery_rate_business_cents_check CHECK ((business_cents >= 0)),
    CONSTRAINT delivery_rate_extra_carton_cents_check CHECK ((extra_carton_cents >= 0)),
    CONSTRAINT delivery_rate_home_cents_check CHECK ((home_cents >= 0)),
    CONSTRAINT delivery_rate_interstate_carton_cents_check CHECK ((interstate_carton_cents >= 0))
);


--
-- Name: TABLE delivery_rate; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.delivery_rate IS 'What the carrier charges for a delivery to one of its zones, ex GST, where that differs from the general figures in farm_business. Typed in Sales, never in the repo (94).';


--
-- Name: delivery_zone; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.delivery_zone (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    farm_id uuid DEFAULT public.current_farm() NOT NULL,
    carrier text DEFAULT 'Blackbird Logistics'::text NOT NULL,
    region text NOT NULL,
    postcode text NOT NULL,
    suburb text NOT NULL,
    zone text NOT NULL,
    mon boolean DEFAULT false NOT NULL,
    tue boolean DEFAULT false NOT NULL,
    wed boolean DEFAULT false NOT NULL,
    thu boolean DEFAULT false NOT NULL,
    fri boolean DEFAULT false NOT NULL,
    sat boolean DEFAULT false NOT NULL,
    note text
);


--
-- Name: COLUMN delivery_zone.note; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.delivery_zone.note IS 'What the carrier''s schedule says beside this suburb, as written ("2 day lead time"). Shown, not calculated with (93).';


--
-- Name: embryo; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.embryo (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    tank text,
    location smallint,
    donor_id uuid,
    donor_ref text,
    sire_id uuid,
    sire_ref text,
    pairing text,
    stage text,
    grade text,
    marking text,
    flush_ref text,
    collected_on date,
    units_in integer,
    cost_inc_gst numeric(10,2),
    notes text,
    retired_on date,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    created_by uuid DEFAULT auth.uid(),
    farm_id uuid DEFAULT public.current_farm() NOT NULL,
    CONSTRAINT embryo_location_check CHECK (((location >= 1) AND (location <= 6))),
    CONSTRAINT embryo_units_in_check CHECK ((units_in >= 0))
);


--
-- Name: TABLE embryo; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.embryo IS 'Frozen embryos. donor_ref and sire_ref hold the names as written, since many are Rupari animals not yet on file.';


--
-- Name: expected_calving; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.expected_calving (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    joining_id uuid,
    dam_id uuid NOT NULL,
    sire_id uuid,
    season text NOT NULL,
    cycle public.cycle_t,
    due_on date,
    resolved_calving_id uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    recorded_by uuid DEFAULT auth.uid(),
    farm_id uuid NOT NULL
);


--
-- Name: farm; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.farm (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    slug text NOT NULL,
    name text NOT NULL,
    address text,
    hostname text,
    logo_url text,
    timezone text DEFAULT 'Australia/Melbourne'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    lat numeric(9,6),
    lng numeric(9,6),
    sg_flock_id text,
    CONSTRAINT farm_sg_flock_id_ck CHECK ((sg_flock_id ~ '^\d{6}$'::text)),
    CONSTRAINT farm_slug_ck CHECK ((slug ~ '^[a-z0-9-]{2,40}$'::text))
);


--
-- Name: TABLE farm; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.farm IS 'Who runs the app on this land. Above property (a PIC): one farm may trade under several PICs.';


--
-- Name: COLUMN farm.hostname; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.farm.hostname IS 'The site name that shows this farm''s name and logo on the login screen. After sign-in the farm comes from membership, not the hostname.';


--
-- Name: COLUMN farm.timezone; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.farm.timezone IS 'Recorded for the day this farm needs; nothing reads it yet. farm_today() is Melbourne until a farm elsewhere exists to test against.';


--
-- Name: COLUMN farm.lat; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.farm.lat IS 'Where the map opens for a farm with no paddocks yet. Looked up once from the address.';


--
-- Name: COLUMN farm.sg_flock_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.farm.sg_flock_id IS 'The six digits Sheep Genetics (MERINOSELECT, LAMBPLAN) knows this flock by, the front of every animal''s Sheep Genetics ID. Null if the farm does not record.';


--
-- Name: farm_business; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.farm_business (
    farm_id uuid DEFAULT public.current_farm() NOT NULL,
    abn text,
    phone text,
    email text,
    website text,
    payment_details text,
    invoice_terms_days integer DEFAULT 14 NOT NULL,
    order_prefix text DEFAULT 'BF'::text NOT NULL,
    first_invoice_no integer DEFAULT 1 NOT NULL,
    email_web_orders boolean DEFAULT false NOT NULL,
    collect_name text,
    collect_street text,
    collect_suburb text,
    collect_state text,
    collect_postcode text,
    collect_window text,
    collect_note text,
    mail_logo_url text,
    carrier_pickup_cents integer,
    carrier_home_cents integer,
    carrier_home_cartons integer,
    carrier_business_cents integer,
    carrier_business_cartons integer,
    carrier_extra_carton_cents integer,
    carrier_interstate_carton_cents integer,
    carrier_fuel_levy_pct numeric(5,2),
    carrier_rates_note text,
    carrier_margin_pct numeric(5,2),
    delivery_metro_zones text,
    delivery_metro_cents integer,
    delivery_metro_extra_cents integer,
    delivery_else_cents integer,
    delivery_else_extra_cents integer,
    CONSTRAINT farm_business_carrier_business_cartons_check CHECK ((carrier_business_cartons > 0)),
    CONSTRAINT farm_business_carrier_business_cents_check CHECK ((carrier_business_cents >= 0)),
    CONSTRAINT farm_business_carrier_extra_carton_cents_check CHECK ((carrier_extra_carton_cents >= 0)),
    CONSTRAINT farm_business_carrier_fuel_levy_pct_check CHECK (((carrier_fuel_levy_pct >= (0)::numeric) AND (carrier_fuel_levy_pct <= (100)::numeric))),
    CONSTRAINT farm_business_carrier_home_cartons_check CHECK ((carrier_home_cartons > 0)),
    CONSTRAINT farm_business_carrier_home_cents_check CHECK ((carrier_home_cents >= 0)),
    CONSTRAINT farm_business_carrier_interstate_carton_cents_check CHECK ((carrier_interstate_carton_cents >= 0)),
    CONSTRAINT farm_business_carrier_margin_pct_check CHECK (((carrier_margin_pct >= (0)::numeric) AND (carrier_margin_pct <= (100)::numeric))),
    CONSTRAINT farm_business_carrier_pickup_cents_check CHECK ((carrier_pickup_cents >= 0)),
    CONSTRAINT farm_business_collect_postcode_check CHECK ((collect_postcode ~ '^[0-9]{4}$'::text)),
    CONSTRAINT farm_business_collect_window_check CHECK ((collect_window ~ '^[0-9]{2}:[0-9]{2}-[0-9]{2}:[0-9]{2}$'::text)),
    CONSTRAINT farm_business_delivery_else_cents_check CHECK ((delivery_else_cents >= 0)),
    CONSTRAINT farm_business_delivery_else_extra_cents_check CHECK ((delivery_else_extra_cents >= 0)),
    CONSTRAINT farm_business_delivery_metro_cents_check CHECK ((delivery_metro_cents >= 0)),
    CONSTRAINT farm_business_delivery_metro_extra_cents_check CHECK ((delivery_metro_extra_cents >= 0))
);


--
-- Name: TABLE farm_business; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.farm_business IS 'What the farm trades as on paper: ABN, contact, bank details. Entered in Sales -> Settings, never in the repo.';


--
-- Name: COLUMN farm_business.email_web_orders; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.farm_business.email_web_orders IS 'Email the customer a confirmation, and the farm a notice, when an order arrives from the website. Off until the mailbox is proven.';


--
-- Name: COLUMN farm_business.collect_name; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.farm_business.collect_name IS 'Where the carrier collects the cartons from: the butcher''s shop. Goes on the collection row of the manifest (Sales -> Delivery).';


--
-- Name: COLUMN farm_business.collect_street; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.farm_business.collect_street IS 'Street address of the collection, as the carrier is to have it. Suburb, state and postcode are their own columns, as on the manifest.';


--
-- Name: COLUMN farm_business.collect_window; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.farm_business.collect_window IS 'When the carrier may collect, as the manifest writes a time window: 11:00-18:00. Blank means that.';


--
-- Name: COLUMN farm_business.collect_note; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.farm_business.collect_note IS 'Instructions for the driver on the collection. Blank means "Pick up from" and the name.';


--
-- Name: COLUMN farm_business.mail_logo_url; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.farm_business.mail_logo_url IS 'The logo at the top of an email to the mailing list: an https address. Empty, the farm''s name is written instead.';


--
-- Name: COLUMN farm_business.carrier_pickup_cents; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.farm_business.carrier_pickup_cents IS 'The carrier''s charge to collect a harvest''s cartons from the butcher, ex GST. With the other carrier_* columns, what a delivery is estimated from (91).';


--
-- Name: COLUMN farm_business.carrier_home_cartons; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.farm_business.carrier_home_cartons IS 'How many cartons the home price covers; each one over is carrier_extra_carton_cents. carrier_business_cartons likewise.';


--
-- Name: COLUMN farm_business.carrier_interstate_carton_cents; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.farm_business.carrier_interstate_carton_cents IS 'A carton''s interstate leg, on top of the delivery itself, for a place on the carrier''s National schedule.';


--
-- Name: COLUMN farm_business.carrier_margin_pct; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.farm_business.carrier_margin_pct IS 'The farm''s margin on delivery: a percentage added to what the carrier should charge to make the price of a delivery. Blank is none (92).';


--
-- Name: COLUMN farm_business.delivery_metro_zones; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.farm_business.delivery_metro_zones IS 'The carrier''s zones charged the metro price, by Zone ID as delivery_zone has it, with commas between. Blank: nowhere is metro (98).';


--
-- Name: COLUMN farm_business.delivery_metro_cents; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.farm_business.delivery_metro_cents IS 'What the customer pays for a delivery of one box to a metro zone, GST INCLUDED: the farm''s price list, shown on the website, and what a new delivery starts with. Unlike carrier_*, which are the carrier''s charges ex GST (98).';


--
-- Name: COLUMN farm_business.delivery_metro_extra_cents; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.farm_business.delivery_metro_extra_cents IS 'Each box after the first, to a metro zone, GST included. Blank: the first box''s price again.';


--
-- Name: COLUMN farm_business.delivery_else_cents; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.farm_business.delivery_else_cents IS 'One box to anywhere else on the carrier''s schedule, GST included. Blank: no price, and the fee is typed.';


--
-- Name: COLUMN farm_business.delivery_else_extra_cents; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.farm_business.delivery_else_extra_cents IS 'Each box after the first, anywhere else, GST included. Blank: the first box''s price again.';


--
-- Name: farm_member; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.farm_member (
    farm_id uuid NOT NULL,
    user_id uuid NOT NULL,
    role public.farm_role_t DEFAULT 'viewer'::public.farm_role_t NOT NULL,
    active boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: TABLE farm_member; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.farm_member IS 'One row per login per farm. A login with no active row belongs nowhere and sees nothing.';


--
-- Name: farm_user; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.farm_user (
    id uuid NOT NULL,
    display_name text NOT NULL,
    phone text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    current_farm_id uuid
);


--
-- Name: feed_adjustment; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.feed_adjustment (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    feed_source_id uuid NOT NULL,
    adjusted_on date DEFAULT CURRENT_DATE NOT NULL,
    qty_delta numeric(10,2) NOT NULL,
    reason text NOT NULL,
    notes text,
    recorded_by uuid DEFAULT auth.uid(),
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    farm_id uuid NOT NULL,
    CONSTRAINT feed_adjustment_qty_delta_check CHECK ((qty_delta <> (0)::numeric))
);


--
-- Name: feed_event; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.feed_event (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    fed_on date DEFAULT CURRENT_DATE NOT NULL,
    ended_on date,
    feed_source_id uuid,
    ration text,
    paddock_id uuid,
    amount text,
    method text,
    notes text,
    recorded_by uuid DEFAULT auth.uid(),
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    qty numeric(10,2),
    is_run boolean DEFAULT false NOT NULL,
    farm_id uuid NOT NULL,
    CONSTRAINT feed_event_check CHECK (((ended_on IS NULL) OR (ended_on >= fed_on))),
    CONSTRAINT feed_event_check1 CHECK (((feed_source_id IS NOT NULL) OR (ration IS NOT NULL)))
);


--
-- Name: COLUMN feed_event.is_run; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.feed_event.is_run IS 'True when the animals stay on this feed (self feeder, ad lib). False for a single feed-out. Only a run accrues days on feed.';


--
-- Name: feed_event_animal; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.feed_event_animal (
    feed_event_id uuid NOT NULL,
    animal_id uuid NOT NULL,
    farm_id uuid NOT NULL
);


--
-- Name: feed_event_ref; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.feed_event_ref (
    feed_event_id uuid NOT NULL,
    stock_code text NOT NULL,
    note text,
    farm_id uuid NOT NULL
);


--
-- Name: TABLE feed_event_ref; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.feed_event_ref IS 'Animals named on the paper feeding record. Resolved into feed_event_animal by feed_resolve_refs() as they appear in the herd; unresolved ones stay visible in v_feed_unmapped rather than being dropped.';


--
-- Name: feed_source; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.feed_source (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    feedstuff text NOT NULL,
    batch_ref text,
    received_on date,
    amount text,
    origin text,
    home_grown boolean DEFAULT false NOT NULL,
    cvd_ref text,
    residue_cert boolean,
    ram_free boolean,
    storage text,
    signed_by text,
    notes text,
    exhausted_on date,
    recorded_by uuid DEFAULT auth.uid(),
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    feed_type text,
    quantity numeric(10,2),
    unit text,
    intake_kg_head_day numeric(6,2),
    farm_id uuid DEFAULT public.current_farm() NOT NULL
);


--
-- Name: COLUMN feed_source.intake_kg_head_day; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.feed_source.intake_kg_head_day IS 'Estimated intake per head per day. Drives the projected empty date only — never a stock figure.';


--
-- Name: harvest; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.harvest (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    farm_id uuid DEFAULT public.current_farm() NOT NULL,
    code text NOT NULL,
    kind text NOT NULL,
    title text,
    harvest_on date NOT NULL,
    butcher_on date,
    pickup_on date,
    delivery_on date,
    interstate_on date,
    interstate_note text,
    butcher_name text,
    pickup_place text,
    pickup_hours text,
    status text DEFAULT 'planned'::text NOT NULL,
    butcher_released_at timestamp with time zone,
    head integer,
    live_kg numeric(8,1),
    carcass_kg numeric(8,1),
    retail_ratio numeric(4,3) DEFAULT 0.66 NOT NULL,
    capacity_kg numeric(8,1),
    kill_fee_cents integer,
    butcher_rate_cents integer,
    carton_fee_cents integer,
    other_cost_cents integer,
    remaining_sheet jsonb,
    butcher_note text,
    note text,
    recorded_by uuid DEFAULT auth.uid(),
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    boxes_for_sale integer,
    collect_on date,
    collect_row boolean DEFAULT true NOT NULL,
    delivery_cost_cents integer,
    CONSTRAINT harvest_boxes_for_sale_check CHECK ((boxes_for_sale >= 0)),
    CONSTRAINT harvest_delivery_cost_cents_check CHECK ((delivery_cost_cents >= 0)),
    CONSTRAINT harvest_head_check CHECK ((head > 0)),
    CONSTRAINT harvest_kind_check CHECK ((kind = ANY (ARRAY['beef'::text, 'lamb'::text]))),
    CONSTRAINT harvest_retail_ratio_check CHECK (((retail_ratio > (0)::numeric) AND (retail_ratio <= (1)::numeric))),
    CONSTRAINT harvest_status_check CHECK ((status = ANY (ARRAY['planned'::text, 'open'::text, 'closed'::text, 'done'::text])))
);


--
-- Name: COLUMN harvest.status; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.harvest.status IS 'planned: dates pencilled, shown on the site as "tbc". open: taking orders. closed: full. done: delivered and paid.';


--
-- Name: COLUMN harvest.kill_fee_cents; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.harvest.kill_fee_cents IS 'What the abattoir charges to kill one animal. A harvest''s kill cost is this for every head (90).';


--
-- Name: COLUMN harvest.boxes_for_sale; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.harvest.boxes_for_sale IS 'How many boxes this harvest has to sell, if typed. Blank means worked out: head x 2 for lamb, for-sale kg / the smallest box for beef. See v_harvest_balance.';


--
-- Name: COLUMN harvest.collect_on; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.harvest.collect_on IS 'The day the carrier collects the cartons from the butcher. Blank means the pick-up day.';


--
-- Name: COLUMN harvest.collect_row; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.harvest.collect_row IS 'Whether the collection is the first row of the carrier''s manifest for this harvest.';


--
-- Name: COLUMN harvest.delivery_cost_cents; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.harvest.delivery_cost_cents IS 'What the carrier billed for this harvest''s deliveries, ex GST, once the bill is in. Until then its summary takes the fees charged less the margin (92).';


--
-- Name: heartbeat; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.heartbeat (
    ok boolean DEFAULT true NOT NULL,
    beat_at timestamp with time zone
);


--
-- Name: heritage; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.heritage (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name text NOT NULL,
    farm_id uuid DEFAULT public.current_farm() NOT NULL
);


--
-- Name: invoice; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.invoice (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    farm_id uuid DEFAULT public.current_farm() NOT NULL,
    invoice_no integer NOT NULL,
    order_id uuid NOT NULL,
    customer_id uuid NOT NULL,
    issued_on date DEFAULT public.farm_today() NOT NULL,
    due_on date,
    bill_to text NOT NULL,
    ship_to text,
    ship_on date,
    ship_via text,
    tracking text,
    note text,
    sent_on date,
    void boolean DEFAULT false NOT NULL,
    recorded_by uuid DEFAULT auth.uid(),
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: invoice_line; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.invoice_line (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    farm_id uuid NOT NULL,
    invoice_id uuid NOT NULL,
    description text NOT NULL,
    qty numeric(9,2) DEFAULT 1 NOT NULL,
    rate_cents integer DEFAULT 0 NOT NULL,
    gst_rate numeric(4,2) DEFAULT 0 NOT NULL,
    shipping boolean DEFAULT false NOT NULL,
    sort integer DEFAULT 0 NOT NULL,
    CONSTRAINT invoice_line_gst_rate_check CHECK ((gst_rate = ANY (ARRAY[(0)::numeric, (10)::numeric])))
);


--
-- Name: joining; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.joining (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    dam_id uuid NOT NULL,
    sire_id uuid,
    cycle public.cycle_t,
    season text,
    attempt integer DEFAULT 1 NOT NULL,
    joined_on date,
    gestation_days integer DEFAULT 285,
    due_on date,
    confidence numeric(3,2),
    notes text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    recorded_by uuid DEFAULT auth.uid(),
    outcome public.joining_outcome_t DEFAULT 'unknown'::public.joining_outcome_t NOT NULL,
    tested_on date,
    bull_out date,
    method text DEFAULT 'natural'::text NOT NULL,
    ai_semen_id uuid,
    paddock_id uuid,
    confidence_pct smallint,
    farm_id uuid NOT NULL,
    CONSTRAINT joining_confidence_ai_ck CHECK (((confidence_pct IS NULL) OR (method = 'ai'::text))),
    CONSTRAINT joining_confidence_check CHECK (((confidence >= (0)::numeric) AND (confidence <= (1)::numeric))),
    CONSTRAINT joining_confidence_pct_check CHECK (((confidence_pct >= 0) AND (confidence_pct <= 100))),
    CONSTRAINT joining_due_after_joined_ck CHECK (((due_on IS NULL) OR (joined_on IS NULL) OR (due_on > joined_on))),
    CONSTRAINT joining_due_needs_joined_ck CHECK (((due_on IS NULL) OR (joined_on IS NOT NULL))),
    CONSTRAINT joining_method_ck CHECK ((method = ANY (ARRAY['ai'::text, 'natural'::text]))),
    CONSTRAINT joining_method_fields_ck CHECK ((((method = 'ai'::text) AND (paddock_id IS NULL)) OR ((method = 'natural'::text) AND (ai_semen_id IS NULL))))
);


--
-- Name: COLUMN joining.gestation_days; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.joining.gestation_days IS 'What was used to work out due_on, copied from the dam at the time. Historical, not current.';


--
-- Name: COLUMN joining.due_on; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.joining.due_on IS 'Worked out from joined_on plus gestation. Meaningless without a service date, so the two are constrained together.';


--
-- Name: COLUMN joining.paddock_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.joining.paddock_id IS 'Bull out only: the mob he ran with. Kept after the paddock is retired.';


--
-- Name: COLUMN joining.confidence_pct; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.joining.confidence_pct IS 'AI only. Operator''s judgement of the insemination, 0-100, recorded before the result is known.';


--
-- Name: order_line; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.order_line (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    farm_id uuid NOT NULL,
    order_id uuid NOT NULL,
    product_option_id uuid,
    description text NOT NULL,
    qty integer DEFAULT 1 NOT NULL,
    size_kg numeric(7,2),
    actual_kg numeric(7,2),
    unit_cents integer DEFAULT 0 NOT NULL,
    discount_cents integer DEFAULT 0 NOT NULL,
    gst_rate numeric(4,2) DEFAULT 0 NOT NULL,
    cartons integer DEFAULT 1 NOT NULL,
    for_butcher boolean DEFAULT true NOT NULL,
    cut_sheet jsonb,
    butcher_note text,
    packed boolean DEFAULT false NOT NULL,
    sort integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    answers jsonb,
    sheet_marks jsonb,
    butcher_comment text,
    butcher_comment_at timestamp with time zone,
    butcher_comment_by uuid,
    CONSTRAINT order_line_cartons_check CHECK ((cartons >= 0)),
    CONSTRAINT order_line_discount_cents_check CHECK ((discount_cents >= 0)),
    CONSTRAINT order_line_gst_rate_check CHECK ((gst_rate = ANY (ARRAY[(0)::numeric, (10)::numeric]))),
    CONSTRAINT order_line_qty_check CHECK ((qty > 0)),
    CONSTRAINT order_line_sheet_marks_ck CHECK (((sheet_marks IS NULL) OR (jsonb_typeof(sheet_marks) = 'object'::text)))
);


--
-- Name: COLUMN order_line.answers; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.order_line.answers IS '{"label": "choice"} for the questions the product asked when this was ordered.';


--
-- Name: COLUMN order_line.sheet_marks; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.order_line.sheet_marks IS 'What is different about the cut sheet for this order: {"<which>|<line name>": {"row": name as it read, "off": true, "why": text, "set": {column heading: text}, "by": farm|butcher, "at": when}}. Read it through sheet_marks_on().';


--
-- Name: COLUMN order_line.butcher_comment; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.order_line.butcher_comment IS 'What the butcher has to say about this pack. Not the farm''s note to the butcher: that is butcher_note.';


--
-- Name: order_payment; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.order_payment (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    farm_id uuid NOT NULL,
    order_id uuid NOT NULL,
    paid_on date DEFAULT public.farm_today() NOT NULL,
    amount_cents integer NOT NULL,
    method text DEFAULT 'bank'::text NOT NULL,
    reference text,
    note text,
    recorded_by uuid DEFAULT auth.uid(),
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT order_payment_amount_cents_check CHECK ((amount_cents <> 0)),
    CONSTRAINT order_payment_method_check CHECK ((method = ANY (ARRAY['bank'::text, 'card'::text, 'cash'::text, 'other'::text])))
);


--
-- Name: paddock; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.paddock (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    property_id uuid,
    name text NOT NULL,
    code text,
    colour text DEFAULT '#4F7A1F'::text,
    geometry jsonb,
    area_ha numeric(8,2),
    sort_order integer DEFAULT 0,
    notes text,
    recorded_by uuid DEFAULT auth.uid(),
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    retired_on date,
    retired_reason text,
    farm_id uuid DEFAULT public.current_farm() NOT NULL
);


--
-- Name: paddock_geometry_log; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.paddock_geometry_log (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    paddock_id uuid NOT NULL,
    geometry jsonb,
    area_ha numeric(8,2),
    valid_from timestamp with time zone,
    valid_to timestamp with time zone DEFAULT now() NOT NULL,
    changed_by uuid DEFAULT auth.uid(),
    farm_id uuid NOT NULL
);


--
-- Name: paddock_lineage; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.paddock_lineage (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    parent_id uuid NOT NULL,
    child_id uuid NOT NULL,
    change public.paddock_change_t NOT NULL,
    changed_on date DEFAULT CURRENT_DATE NOT NULL,
    notes text,
    recorded_by uuid DEFAULT auth.uid(),
    farm_id uuid NOT NULL
);


--
-- Name: paddock_stay; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.paddock_stay (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    animal_id uuid NOT NULL,
    paddock_id uuid NOT NULL,
    moved_in date DEFAULT CURRENT_DATE NOT NULL,
    moved_out date,
    reason text,
    recorded_by uuid DEFAULT auth.uid(),
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    farm_id uuid NOT NULL,
    CONSTRAINT paddock_stay_check CHECK (((moved_out IS NULL) OR (moved_out >= moved_in)))
);


--
-- Name: past_order; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.past_order (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    farm_id uuid DEFAULT public.current_farm() NOT NULL,
    source text DEFAULT 'squarespace'::text NOT NULL,
    ref text NOT NULL,
    customer_id uuid,
    email text,
    placed_at timestamp with time zone NOT NULL,
    paid_status text,
    fulfil_status text,
    fulfilled_at timestamp with time zone,
    cancelled_at timestamp with time zone,
    subtotal_cents integer DEFAULT 0 NOT NULL,
    shipping_cents integer DEFAULT 0 NOT NULL,
    tax_cents integer DEFAULT 0 NOT NULL,
    refunded_cents integer DEFAULT 0 NOT NULL,
    total_cents integer DEFAULT 0 NOT NULL,
    ship_method text,
    lines jsonb DEFAULT '[]'::jsonb NOT NULL,
    bill_name text,
    bill_street text,
    bill_suburb text,
    bill_state text,
    bill_postcode text,
    bill_phone text,
    ship_name text,
    ship_street text,
    ship_suburb text,
    ship_state text,
    ship_postcode text,
    ship_phone text,
    note text,
    payment_method text,
    payment_ref text,
    imported_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT past_order_lines_ck CHECK ((jsonb_typeof(lines) = 'array'::text))
);


--
-- Name: TABLE past_order; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.past_order IS 'Orders taken by a shop that came before this one, kept to look back on. Not customer_order: the totals are what that shop took (a deposit), and nothing is added up from them.';


--
-- Name: planned_joining; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.planned_joining (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    dam_id uuid NOT NULL,
    method public.joining_method_t DEFAULT 'natural'::public.joining_method_t NOT NULL,
    sire_id uuid,
    ai_semen_id uuid,
    paddock_id uuid,
    season text NOT NULL,
    cycle public.cycle_t,
    planned_on date,
    gestation_days smallint,
    notes text,
    joining_id uuid,
    cancelled_on date,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    created_by uuid DEFAULT auth.uid(),
    farm_id uuid NOT NULL,
    attempt smallint DEFAULT 1 NOT NULL,
    CONSTRAINT planned_joining_attempt_ck CHECK (((attempt >= 1) AND (attempt <= 9))),
    CONSTRAINT planned_joining_gestation_days_check CHECK (((gestation_days >= 130) AND (gestation_days <= 310))),
    CONSTRAINT planned_joining_method_fields_ck CHECK ((((method = 'ai'::public.joining_method_t) AND (paddock_id IS NULL)) OR ((method = 'natural'::public.joining_method_t) AND (ai_semen_id IS NULL))))
);


--
-- Name: TABLE planned_joining; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.planned_joining IS 'Who is to go to which bull or straw, and when. Not a mating: nothing here counts on Due, in conception rates or against the tank. joining_id is set by trigger when the joining is recorded; cancelled_on when the plan is dropped.';


--
-- Name: COLUMN planned_joining.planned_on; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.planned_joining.planned_on IS 'When it is meant to happen. Null is allowed: the who can be decided before the when.';


--
-- Name: COLUMN planned_joining.gestation_days; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.planned_joining.gestation_days IS 'Nominated for this plan only. Null = the dam''s own figure, else the species default. Does not rewrite the dam.';


--
-- Name: COLUMN planned_joining.attempt; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.planned_joining.attempt IS 'Which join this is the plan for: 1 the first choice, 2 the back-up, 3 usually the bull. Same numbering as joining.attempt.';


--
-- Name: product; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.product (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    farm_id uuid DEFAULT public.current_farm() NOT NULL,
    slug text NOT NULL,
    name text NOT NULL,
    kind text DEFAULT 'other'::text NOT NULL,
    summary text,
    description text,
    image_url text,
    deposit_cents integer DEFAULT 0 NOT NULL,
    gst_rate numeric(4,2) DEFAULT 0 NOT NULL,
    from_harvest boolean DEFAULT true NOT NULL,
    local_only boolean DEFAULT false NOT NULL,
    cut_sheet jsonb,
    active boolean DEFAULT true NOT NULL,
    sort integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    questions jsonb,
    CONSTRAINT product_deposit_cents_check CHECK ((deposit_cents >= 0)),
    CONSTRAINT product_gst_rate_check CHECK ((gst_rate = ANY (ARRAY[(0)::numeric, (10)::numeric]))),
    CONSTRAINT product_kind_check CHECK ((kind = ANY (ARRAY['beef'::text, 'lamb'::text, 'other'::text]))),
    CONSTRAINT product_slug_ck CHECK ((slug ~ '^[a-z0-9-]{2,60}$'::text))
);


--
-- Name: COLUMN product.deposit_cents; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.product.deposit_cents IS 'Asked for per pack when the order is placed. The balance is invoiced once it is packed.';


--
-- Name: COLUMN product.cut_sheet; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.product.cut_sheet IS '{"columns": [...], "rows": [[...], ...], "notes": [[label, text], ...]} — what the butcher is asked to do for one pack.';


--
-- Name: COLUMN product.questions; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.product.questions IS '[{"label", "choices": [...]}] — asked once per pack on the order form. Choices only; the first is the default. [] means none, on purpose.';


--
-- Name: product_option; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.product_option (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    farm_id uuid NOT NULL,
    product_id uuid NOT NULL,
    sku text,
    name text NOT NULL,
    label text,
    size_kg numeric(7,2),
    price_cents integer NOT NULL,
    cartons integer DEFAULT 1 NOT NULL,
    sheet_multiple numeric(5,2) DEFAULT 1 NOT NULL,
    cut_sheet jsonb,
    active boolean DEFAULT true NOT NULL,
    sort integer DEFAULT 0 NOT NULL,
    CONSTRAINT product_option_cartons_check CHECK ((cartons >= 0)),
    CONSTRAINT product_option_price_cents_check CHECK ((price_cents >= 0))
);


--
-- Name: property; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.property (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    pic text NOT NULL,
    name text,
    is_own boolean DEFAULT false NOT NULL,
    address text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    is_primary boolean DEFAULT false NOT NULL,
    trading_name text,
    farm_id uuid DEFAULT public.current_farm() NOT NULL
);


--
-- Name: COLUMN property.is_primary; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.property.is_primary IS 'The registration this farm itself trades under. Drives page letterheads and where new paddocks are attached. Exactly one per farm.';


--
-- Name: record_change_log; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.record_change_log (
    id bigint NOT NULL,
    table_name text NOT NULL,
    row_id uuid NOT NULL,
    action text NOT NULL,
    old_row jsonb,
    new_row jsonb,
    changed_by uuid DEFAULT auth.uid(),
    changed_at timestamp with time zone DEFAULT now() NOT NULL,
    farm_id uuid DEFAULT public.current_farm() NOT NULL,
    CONSTRAINT record_change_log_action_check CHECK ((action = ANY (ARRAY['update'::text, 'delete'::text])))
);


--
-- Name: record_change_log_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.record_change_log_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: record_change_log_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.record_change_log_id_seq OWNED BY public.record_change_log.id;


--
-- Name: shearing; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.shearing (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    shorn_on date NOT NULL,
    kind public.shearing_kind_t DEFAULT 'shearing'::public.shearing_kind_t NOT NULL,
    description text,
    contractor text,
    bales numeric(6,2),
    micron numeric(4,1),
    notes text,
    recorded_by uuid DEFAULT auth.uid(),
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    farm_id uuid DEFAULT public.current_farm() NOT NULL,
    CONSTRAINT shearing_bales_check CHECK ((bales >= (0)::numeric)),
    CONSTRAINT shearing_micron_check CHECK ((micron > (0)::numeric))
);


--
-- Name: shearing_animal; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.shearing_animal (
    shearing_id uuid NOT NULL,
    animal_id uuid NOT NULL,
    farm_id uuid NOT NULL
);


--
-- Name: spray_event; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.spray_event (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    applied_on date NOT NULL,
    crop_treated text,
    water_rate_l_ha numeric(8,2),
    method text,
    wind_direction text,
    wind_speed_kmh numeric(5,1),
    applied_by text,
    applied_by_contact text,
    notes text,
    recorded_by uuid DEFAULT auth.uid(),
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    farm_id uuid DEFAULT public.current_farm() NOT NULL,
    CONSTRAINT spray_event_wind_speed_kmh_check CHECK (((wind_speed_kmh IS NULL) OR (wind_speed_kmh >= (0)::numeric)))
);


--
-- Name: TABLE spray_event; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.spray_event IS 'LPA Section 3B — one application of chemical to a paddock or crop.';


--
-- Name: COLUMN spray_event.water_rate_l_ha; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.spray_event.water_rate_l_ha IS 'Total spray volume per hectare. The chemical rate lives on each product.';


--
-- Name: spray_paddock; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.spray_paddock (
    spray_event_id uuid NOT NULL,
    paddock_id uuid NOT NULL,
    area_ha numeric(8,2),
    location_note text,
    farm_id uuid NOT NULL,
    CONSTRAINT spray_paddock_area_ha_check CHECK (((area_ha IS NULL) OR (area_ha > (0)::numeric)))
);


--
-- Name: TABLE spray_paddock; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.spray_paddock IS 'Which paddocks one pass covered. Area is per paddock, not per pass.';


--
-- Name: spray_product; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.spray_product (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    spray_event_id uuid NOT NULL,
    product_name text NOT NULL,
    active_ingredient text,
    chemical_rate text,
    batch_number text,
    graze_withhold_days integer,
    harvest_withhold_days integer,
    esi_days integer,
    notes text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    farm_id uuid NOT NULL,
    CONSTRAINT spray_product_esi_days_check CHECK (((esi_days IS NULL) OR (esi_days >= 0))),
    CONSTRAINT spray_product_graze_withhold_days_check CHECK (((graze_withhold_days IS NULL) OR (graze_withhold_days >= 0))),
    CONSTRAINT spray_product_harvest_withhold_days_check CHECK (((harvest_withhold_days IS NULL) OR (harvest_withhold_days >= 0)))
);


--
-- Name: TABLE spray_product; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.spray_product IS 'One product in one pass. A tank mix is several rows against one spray_event.';


--
-- Name: COLUMN spray_product.graze_withhold_days; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.spray_product.graze_withhold_days IS 'Label days before stock may graze. NULL means unknown, which is NOT the same as zero.';


--
-- Name: subscriber; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.subscriber (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    farm_id uuid DEFAULT public.current_farm() NOT NULL,
    email text NOT NULL,
    first_name text,
    last_name text,
    state text,
    status text DEFAULT 'subscribed'::text NOT NULL,
    status_on timestamp with time zone DEFAULT now() NOT NULL,
    status_note text,
    opted_in_on timestamp with time zone,
    source text,
    recorded_by uuid DEFAULT auth.uid(),
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    token uuid DEFAULT gen_random_uuid() NOT NULL,
    interest text[] DEFAULT '{}'::text[] NOT NULL,
    interest_on timestamp with time zone,
    CONSTRAINT subscriber_email_ck CHECK ((email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'::text)),
    CONSTRAINT subscriber_status_check CHECK ((status = ANY (ARRAY['subscribed'::text, 'unsubscribed'::text, 'bounced'::text])))
);


--
-- Name: TABLE subscriber; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.subscriber IS 'The mailing list, with everyone who has left it. Only status = subscribed may be written to.';


--
-- Name: COLUMN subscriber.token; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.subscriber.token IS 'What this person''s unsubscribe link carries. Random; says nothing about them.';


--
-- Name: COLUMN subscriber.interest; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.subscriber.interest IS 'The kinds (beef, lamb) this person asked on the website to be told about, while they could not be ordered (96).';


--
-- Name: COLUMN subscriber.interest_on; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.subscriber.interest_on IS 'When they last asked. Null for someone who never asked on the website (96).';


--
-- Name: treatment; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.treatment (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    treated_on date NOT NULL,
    description text,
    product_name text NOT NULL,
    batch_number text,
    product_expiry date,
    dose_rate text,
    route text,
    withholding_days integer,
    esi_days integer,
    safe_for_slaughter date GENERATED ALWAYS AS ((treated_on + COALESCE(withholding_days, 0))) STORED,
    treated_by text,
    treated_by_contact text,
    adverse_reaction text,
    broken_needle boolean DEFAULT false NOT NULL,
    equipment_clean boolean,
    notes text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    recorded_by uuid DEFAULT auth.uid(),
    farm_id uuid DEFAULT public.current_farm() NOT NULL
);


--
-- Name: treatment_animal; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.treatment_animal (
    treatment_id uuid NOT NULL,
    animal_id uuid NOT NULL,
    farm_id uuid NOT NULL
);


--
-- Name: user_pref; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.user_pref (
    user_id uuid NOT NULL,
    prefs jsonb DEFAULT '{}'::jsonb NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: v_ai_semen; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_ai_semen WITH (security_invoker='on') AS
 SELECT s.id,
    s.sire_id,
    s.sire_name,
    s.breed,
    s.straw_code,
    s.batch_code,
    s.tank,
    s.supplier,
    s.collected_on,
    s.straws_in,
    s.notes,
    s.retired_on,
    s.created_at,
    s.created_by,
    s.location,
    s.marking,
    s.horn_status,
    s.price_per_straw,
    s.cost_inc_gst,
    s.mark_colour,
    s.straw_desc,
    s.straw_size,
    s.goblet,
    NULLIF(concat_ws(' · '::text, s.mark_colour, s.straw_desc, NULLIF(s.straw_size, ''::text), s.goblet), ''::text) AS shelf_label,
    COALESCE(t.on_hand, (0)::numeric) AS straws_left,
    COALESCE(t.used, (0)::numeric) AS straws_used,
    COALESCE(a.stock_code, a.name, s.sire_name) AS sire_label,
    t.last_moved
   FROM ((public.ai_semen s
     LEFT JOIN public.animal a ON ((a.id = s.sire_id)))
     LEFT JOIN LATERAL ( SELECT sum(cryo_txn.qty) AS on_hand,
            (- sum(cryo_txn.qty) FILTER (WHERE (cryo_txn.kind = 'used'::public.cryo_kind_t))) AS used,
            max(cryo_txn.on_date) AS last_moved
           FROM public.cryo_txn
          WHERE (cryo_txn.ai_semen_id = s.id)) t ON (true));


--
-- Name: v_animal_clearance; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_animal_clearance WITH (security_invoker='on') AS
 SELECT a.id AS animal_id,
    a.stock_code,
    max(t.safe_for_slaughter) AS clear_domestic,
    max((t.treated_on + COALESCE(t.esi_days, 0))) AS clear_export,
    max(t.treated_on) AS last_treated,
    (max(t.safe_for_slaughter) > CURRENT_DATE) AS within_whp,
    (max((t.treated_on + COALESCE(t.esi_days, 0))) > CURRENT_DATE) AS within_esi
   FROM ((public.animal a
     LEFT JOIN public.treatment_animal ta ON ((ta.animal_id = a.id)))
     LEFT JOIN public.treatment t ON ((t.id = ta.treatment_id)))
  WHERE (a.origin <> 'reference'::public.origin_t)
  GROUP BY a.id, a.stock_code;


--
-- Name: v_feed_cover; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_feed_cover WITH (security_invoker='on') AS
 SELECT fa.animal_id,
    fe.id AS feed_event_id,
    fe.fed_on,
    fe.ended_on,
    fe.feed_source_id,
    fe.ration,
    fe.paddock_id
   FROM (public.feed_event fe
     JOIN public.feed_event_animal fa ON ((fa.feed_event_id = fe.id)))
UNION
 SELECT s.animal_id,
    fe.id AS feed_event_id,
    fe.fed_on,
    fe.ended_on,
    fe.feed_source_id,
    fe.ration,
    fe.paddock_id
   FROM (public.feed_event fe
     JOIN public.paddock_stay s ON (((s.paddock_id = fe.paddock_id) AND (s.moved_in <= COALESCE(fe.ended_on, CURRENT_DATE)) AND ((s.moved_out IS NULL) OR (s.moved_out >= fe.fed_on)))))
  WHERE (fe.paddock_id IS NOT NULL);


--
-- Name: v_feed_load; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_feed_load WITH (security_invoker='on') AS
 SELECT fe.id AS feed_event_id,
    fe.feed_source_id,
    fe.fed_on,
    fe.ended_on,
    fs.feedstuff,
    fs.unit,
    fe.qty,
    public.feed_qty_kg(fe.qty, fs.unit) AS qty_kg,
    fs.intake_kg_head_day AS rate,
    hd.head,
        CASE
            WHEN ((public.feed_qty_kg(fe.qty, fs.unit) IS NOT NULL) AND (fs.intake_kg_head_day > (0)::numeric) AND (hd.head > 0)) THEN round((public.feed_qty_kg(fe.qty, fs.unit) / ((hd.head)::numeric * fs.intake_kg_head_day)))
            ELSE NULL::numeric
        END AS est_days,
        CASE
            WHEN ((public.feed_qty_kg(fe.qty, fs.unit) IS NOT NULL) AND (fs.intake_kg_head_day > (0)::numeric) AND (hd.head > 0)) THEN (fe.fed_on + (round((public.feed_qty_kg(fe.qty, fs.unit) / ((hd.head)::numeric * fs.intake_kg_head_day))))::integer)
            ELSE NULL::date
        END AS est_empty_on,
    (CURRENT_DATE - fe.fed_on) AS days_out,
    hd.head_unmapped
   FROM ((public.feed_event fe
     JOIN public.feed_source fs ON ((fs.id = fe.feed_source_id)))
     LEFT JOIN LATERAL ( SELECT (( SELECT count(DISTINCT c.animal_id) AS count
                   FROM public.v_feed_cover c
                  WHERE (c.feed_event_id = fe.id)) + ( SELECT count(*) AS count
                   FROM public.feed_event_ref r
                  WHERE ((r.feed_event_id = fe.id) AND (NOT (EXISTS ( SELECT 1
                           FROM public.animal a
                          WHERE ((a.stock_code = r.stock_code) AND (a.origin <> 'reference'::public.origin_t)))))))) AS head,
            ( SELECT count(*) AS count
                   FROM public.feed_event_ref r
                  WHERE ((r.feed_event_id = fe.id) AND (NOT (EXISTS ( SELECT 1
                           FROM public.animal a
                          WHERE ((a.stock_code = r.stock_code) AND (a.origin <> 'reference'::public.origin_t))))))) AS head_unmapped) hd ON (true));


--
-- Name: v_animal_feed; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_animal_feed WITH (security_invoker='on') AS
 WITH runs AS (
         SELECT c.animal_id,
            c.fed_on,
            c.feed_event_id,
            COALESCE(fs.feedstuff, c.ration) AS feedstuff
           FROM ((public.v_feed_cover c
             JOIN public.feed_event fe ON (((fe.id = c.feed_event_id) AND fe.is_run)))
             LEFT JOIN public.feed_source fs ON ((fs.id = c.feed_source_id)))
          WHERE ((c.ended_on IS NULL) AND (c.fed_on <= CURRENT_DATE))
        ), latest AS (
         SELECT DISTINCT ON (runs.animal_id) runs.animal_id,
            runs.feed_event_id
           FROM runs
          ORDER BY runs.animal_id, runs.fed_on DESC
        )
 SELECT r.animal_id,
    min(r.fed_on) AS on_feed_since,
    (CURRENT_DATE - min(r.fed_on)) AS days_on_feed,
    count(*) AS open_runs,
    string_agg(DISTINCT r.feedstuff, ', '::text) AS feedstuff,
    max(l.est_empty_on) AS est_empty_on,
    (max(l.est_empty_on) - CURRENT_DATE) AS est_days_left
   FROM ((runs r
     JOIN latest lt ON ((lt.animal_id = r.animal_id)))
     LEFT JOIN public.v_feed_load l ON ((l.feed_event_id = lt.feed_event_id)))
  GROUP BY r.animal_id;


--
-- Name: v_animal_feed_last; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_animal_feed_last WITH (security_invoker='on') AS
 SELECT DISTINCT ON (c.animal_id) c.animal_id,
    c.fed_on AS last_run_from,
    c.ended_on AS off_feed_on,
    (c.ended_on - c.fed_on) AS days_fed_last,
    COALESCE(fs.feedstuff, c.ration) AS last_feedstuff
   FROM ((public.v_feed_cover c
     JOIN public.feed_event fe ON (((fe.id = c.feed_event_id) AND fe.is_run)))
     LEFT JOIN public.feed_source fs ON ((fs.id = c.feed_source_id)))
  WHERE (c.ended_on IS NOT NULL)
  ORDER BY c.animal_id, c.ended_on DESC, c.fed_on;


--
-- Name: weight_event; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.weight_event (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    animal_id uuid NOT NULL,
    weighed_on date NOT NULL,
    weight_kg numeric(7,2) NOT NULL,
    method text,
    notes text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    recorded_by uuid DEFAULT auth.uid(),
    farm_id uuid NOT NULL,
    CONSTRAINT weight_event_weight_kg_check CHECK ((weight_kg > (0)::numeric))
);


--
-- Name: v_animal_current; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_animal_current WITH (security_invoker='on') AS
 SELECT a.id,
    a.stock_code,
    a.year_letter,
    a.herd_number,
    a.name,
    a.nlis_tag,
    a.origin,
    a.sex,
    a.dob,
    a.breed,
    a.grade,
    a.coat_colour,
    a.horn,
    a.marking_code,
    a.birth_weight_kg,
    a.born_as,
    a.weaned_on,
    a.notes,
    a.purchased_on,
    a.purchase_note,
    a.heritage_id,
    h.name AS heritage_name,
    a.property_id,
    pr.pic,
    a.origin_property_id,
    opr.pic AS origin_pic,
    a.sire_id,
    COALESCE(sire.name, sire.stock_code) AS sire_name,
    a.dam_id,
    dam.stock_code AS dam_code,
    dam.name AS dam_name,
    (CURRENT_DATE - a.dob) AS age_days,
    round((((CURRENT_DATE - a.dob))::numeric / 30.4375), 2) AS age_months,
    round((((CURRENT_DATE - a.dob))::numeric / 365.25), 2) AS age_years,
    s.life_state,
    s.class,
    w.weight_kg AS last_weight_kg,
    w.weighed_on AS last_weighed_on,
        CASE
            WHEN ((w.weight_kg IS NOT NULL) AND (a.birth_weight_kg IS NOT NULL) AND (w.weighed_on > a.dob)) THEN round(((w.weight_kg - a.birth_weight_kg) / ((w.weighed_on - a.dob))::numeric), 4)
            ELSE NULL::numeric
        END AS adg_kg_per_day,
    pk.id AS paddock_id,
    pk.name AS paddock_name,
    pk.colour AS paddock_colour,
    st.moved_in AS in_paddock_since,
    cl.clear_domestic,
    cl.within_whp,
    ex.effective_on AS exit_on,
    ex.life_state AS exit_state,
    ex.id AS exit_status_id,
    ex.reason AS exit_reason,
    a.species,
    a.gestation_days,
    sire.stock_code AS sire_code,
    fd.on_feed_since,
    fd.days_on_feed,
    fd.feedstuff AS on_feed_feedstuff,
    fd.est_empty_on,
    fd.est_days_left,
    lf.off_feed_on,
    lf.days_fed_last,
    lf.last_feedstuff
   FROM (((((((((((((public.animal a
     LEFT JOIN public.animal dam ON ((dam.id = a.dam_id)))
     LEFT JOIN public.animal sire ON ((sire.id = a.sire_id)))
     LEFT JOIN public.heritage h ON ((h.id = a.heritage_id)))
     LEFT JOIN public.property pr ON ((pr.id = a.property_id)))
     LEFT JOIN public.property opr ON ((opr.id = a.origin_property_id)))
     LEFT JOIN LATERAL ( SELECT animal_status.life_state,
            animal_status.class
           FROM public.animal_status
          WHERE ((animal_status.animal_id = a.id) AND (animal_status.effective_on <= CURRENT_DATE))
          ORDER BY animal_status.effective_on DESC
         LIMIT 1) s ON (true))
     LEFT JOIN LATERAL ( SELECT weight_event.weight_kg,
            weight_event.weighed_on
           FROM public.weight_event
          WHERE (weight_event.animal_id = a.id)
          ORDER BY weight_event.weighed_on DESC
         LIMIT 1) w ON (true))
     LEFT JOIN LATERAL ( SELECT paddock_stay.paddock_id,
            paddock_stay.moved_in
           FROM public.paddock_stay
          WHERE ((paddock_stay.animal_id = a.id) AND (paddock_stay.moved_out IS NULL))
         LIMIT 1) st ON (true))
     LEFT JOIN LATERAL ( SELECT animal_status.id,
            animal_status.effective_on,
            animal_status.life_state,
            animal_status.reason
           FROM public.animal_status
          WHERE ((animal_status.animal_id = a.id) AND (animal_status.life_state <> 'alive'::public.life_state_t))
          ORDER BY animal_status.effective_on
         LIMIT 1) ex ON (true))
     LEFT JOIN public.paddock pk ON ((pk.id = st.paddock_id)))
     LEFT JOIN public.v_animal_clearance cl ON ((cl.animal_id = a.id)))
     LEFT JOIN public.v_animal_feed fd ON ((fd.animal_id = a.id)))
     LEFT JOIN public.v_animal_feed_last lf ON ((lf.animal_id = a.id)))
  WHERE (a.origin <> 'reference'::public.origin_t);


--
-- Name: v_asbv_latest; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_asbv_latest WITH (security_invoker='on') AS
 SELECT DISTINCT ON (v.animal_id, v.trait) v.animal_id,
    v.trait,
    v.value,
    v.accuracy,
    r.analysis_on,
    r.id AS run_id
   FROM (public.asbv v
     JOIN public.asbv_run r ON ((r.id = v.run_id)))
  ORDER BY v.animal_id, v.trait, r.analysis_on DESC, r.imported_at DESC;


--
-- Name: v_breeding_stock; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_breeding_stock WITH (security_invoker='on') AS
 SELECT id,
    name,
    stock_code,
    sex,
    origin,
    COALESCE(NULLIF(TRIM(BOTH FROM concat_ws(' '::text, stock_code, name)), ''::text), 'Unnamed'::text) AS label,
    species
   FROM public.animal a
  WHERE ((origin = 'reference'::public.origin_t) OR (sex = ANY (ARRAY['female'::public.sex_t, 'male'::public.sex_t])));


--
-- Name: v_campaign; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_campaign WITH (security_invoker='on') AS
 SELECT c.id,
    c.farm_id,
    c.subject,
    c.preview,
    c.heading,
    c.lead,
    c.photo_url,
    c.body,
    c.button_label,
    c.button_url,
    c.status,
    c.sent_at,
    c.recipients,
    c.created_at,
    COALESCE(n.queued, 0) AS queued,
    COALESCE(n.sending, 0) AS sending,
    COALESCE(n.sent, 0) AS sent,
    COALESCE(n.failed, 0) AS failed
   FROM (public.campaign c
     LEFT JOIN LATERAL ( SELECT (count(*) FILTER (WHERE (m.status = 'queued'::text)))::integer AS queued,
            (count(*) FILTER (WHERE (m.status = 'sending'::text)))::integer AS sending,
            (count(*) FILTER (WHERE (m.status = 'sent'::text)))::integer AS sent,
            (count(*) FILTER (WHERE (m.status = 'failed'::text)))::integer AS failed
           FROM public.mail m
          WHERE (m.campaign_id = c.id)) n ON (true));


--
-- Name: v_consignment; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_consignment AS
SELECT
    NULL::uuid AS id,
    NULL::public.consign_dir_t AS direction,
    NULL::date AS consigned_on,
    NULL::public.nvd_kind_t AS nvd_kind,
    NULL::text AS nvd_serial,
    NULL::text AS waybill_no,
    NULL::text AS nlis_upload_id,
    NULL::date AS nlis_sent_on,
    NULL::public.destination_t AS destination_kind,
    NULL::text AS destination,
    NULL::text AS destination_pic,
    NULL::text AS counterparty,
    NULL::text AS carrier,
    NULL::text AS vehicle_rego,
    NULL::integer AS head_declared,
    NULL::text AS notes,
    NULL::boolean AS q_owned_since_birth,
    NULL::boolean AS q_ram_fed,
    NULL::boolean AS q_byproduct_fed,
    NULL::boolean AS q_within_whp,
    NULL::boolean AS q_hgp_treated,
    NULL::boolean AS q_chemical_risk,
    NULL::boolean AS q_movement_restriction,
    NULL::text AS declared_by,
    NULL::date AS declared_on,
    NULL::uuid AS recorded_by,
    NULL::timestamp with time zone AS created_at,
    NULL::text AS recorded_by_name,
    NULL::bigint AS head,
    NULL::text AS tags,
    NULL::numeric AS total_kg,
    NULL::numeric AS total_ex_gst,
    NULL::bigint AS edits,
    NULL::text AS species;


--
-- Name: v_embryo; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_embryo WITH (security_invoker='on') AS
 SELECT e.id,
    e.tank,
    e.location,
    e.donor_id,
    e.donor_ref,
    e.sire_id,
    e.sire_ref,
    e.pairing,
    e.stage,
    e.grade,
    e.marking,
    e.flush_ref,
    e.collected_on,
    e.units_in,
    e.cost_inc_gst,
    e.notes,
    e.retired_on,
    e.created_at,
    e.created_by,
    COALESCE(t.on_hand, (0)::numeric) AS units_left,
    COALESCE(t.used, (0)::numeric) AS units_used,
    COALESCE(d.stock_code, d.name, e.donor_ref) AS donor_label,
    COALESCE(sa.stock_code, sa.name, e.sire_ref) AS sire_label,
    t.last_moved
   FROM (((public.embryo e
     LEFT JOIN public.animal d ON ((d.id = e.donor_id)))
     LEFT JOIN public.animal sa ON ((sa.id = e.sire_id)))
     LEFT JOIN LATERAL ( SELECT sum(cryo_txn.qty) AS on_hand,
            (- sum(cryo_txn.qty) FILTER (WHERE (cryo_txn.kind = 'used'::public.cryo_kind_t))) AS used,
            max(cryo_txn.on_date) AS last_moved
           FROM public.cryo_txn
          WHERE (cryo_txn.embryo_id = e.id)) t ON (true));


--
-- Name: v_cryo_location; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_cryo_location WITH (security_invoker='on') AS
 SELECT v_ai_semen.tank,
    v_ai_semen.location,
    'semen'::text AS holds,
    (count(*))::integer AS entries,
    sum(v_ai_semen.straws_left) AS units
   FROM public.v_ai_semen
  WHERE ((v_ai_semen.retired_on IS NULL) AND (v_ai_semen.tank IS NOT NULL))
  GROUP BY v_ai_semen.tank, v_ai_semen.location
UNION ALL
 SELECT v_embryo.tank,
    v_embryo.location,
    'embryo'::text AS holds,
    (count(*))::integer AS entries,
    sum(v_embryo.units_left) AS units
   FROM public.v_embryo
  WHERE ((v_embryo.retired_on IS NULL) AND (v_embryo.tank IS NOT NULL))
  GROUP BY v_embryo.tank, v_embryo.location
  ORDER BY 1, 2, 3;


--
-- Name: v_cryo_unmapped; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_cryo_unmapped WITH (security_invoker='on') AS
 SELECT t.female_ref,
    public.cryo_ref_code(t.female_ref) AS reads_as,
    count(*) AS times,
    min(t.on_date) AS first_used,
    max(t.on_date) AS last_used,
    string_agg(DISTINCT COALESCE(s.sire_name, e.pairing), '; '::text) AS to_which,
        CASE
            WHEN (public.cryo_ref_code(t.female_ref) IS NULL) THEN 'no tag in the name'::text
            ELSE 'tag reads clean but no such animal'::text
        END AS why
   FROM ((public.cryo_txn t
     LEFT JOIN public.ai_semen s ON ((s.id = t.ai_semen_id)))
     LEFT JOIN public.embryo e ON ((e.id = t.embryo_id)))
  WHERE ((t.female_id IS NULL) AND (t.female_ref IS NOT NULL))
  GROUP BY t.female_ref
  ORDER BY
        CASE
            WHEN (public.cryo_ref_code(t.female_ref) IS NULL) THEN 'no tag in the name'::text
            ELSE 'tag reads clean but no such animal'::text
        END, (count(*)) DESC, t.female_ref;


--
-- Name: VIEW v_cryo_unmapped; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON VIEW public.v_cryo_unmapped IS 'Females named on the register but not on file. reads_as shows what the tag was taken to be, so a bad reading is visible rather than silent.';


--
-- Name: v_order; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_order WITH (security_invoker='on') AS
 SELECT o.id,
    o.farm_id,
    o.order_no,
    public.order_ref(fb.order_prefix, o.order_no) AS ref,
    o.customer_id,
    c.name AS customer_name,
    c.company AS customer_company,
    c.email AS customer_email,
    c.phone AS customer_phone,
    o.harvest_id,
    h.code AS harvest_code,
    h.kind AS harvest_kind,
    o.placed_on,
    o.source,
    o.status,
    o.fulfilment,
    COALESCE(NULLIF(o.ship_name, ''::text),
        CASE
            WHEN d.theirs THEN NULLIF(c.delivery_name, ''::text)
            ELSE NULL::text
        END, c.name) AS to_name,
    COALESCE(NULLIF(o.ship_phone, ''::text),
        CASE
            WHEN d.theirs THEN NULLIF(c.delivery_phone, ''::text)
            ELSE NULL::text
        END, c.phone) AS to_phone,
    COALESCE(NULLIF(o.ship_alt_phone, ''::text), c.alt_phone) AS to_alt_phone,
    a.street AS to_street,
    a.suburb AS to_suburb,
    a.state AS to_state,
    a.postcode AS to_postcode,
    o.ship_name,
    o.ship_phone,
    o.ship_alt_phone,
    o.ship_street,
    o.ship_suburb,
    o.ship_state,
    o.ship_postcode,
    o.ship_type,
    o.ship_instructions,
    o.deliver_on,
    o.delivery_fee_cents,
    o.carrier,
    o.carrier_ref,
    o.carrier_no,
    o.tracking_url,
    o.customer_note,
    o.note,
    o.created_at,
    COALESCE(t.items, ''::text) AS items,
    (COALESCE(t.packs, (0)::bigint))::integer AS packs,
    COALESCE(t.kg, (0)::numeric) AS kg,
    t.actual_kg,
    (COALESCE(t.cartons, (0)::bigint))::integer AS cartons,
    (COALESCE(t.goods_cents, (0)::bigint))::integer AS goods_cents,
    ((COALESCE(t.gst_cents, (0)::numeric) + round(((o.delivery_fee_cents)::numeric * 0.10))))::integer AS gst_cents,
    (((((COALESCE(t.goods_cents, (0)::bigint) + o.delivery_fee_cents))::numeric + COALESCE(t.gst_cents, (0)::numeric)) + round(((o.delivery_fee_cents)::numeric * 0.10))))::integer AS total_cents,
    (COALESCE(p.paid_cents, (0)::bigint))::integer AS paid_cents,
    ((((((COALESCE(t.goods_cents, (0)::bigint) + o.delivery_fee_cents))::numeric + COALESCE(t.gst_cents, (0)::numeric)) + round(((o.delivery_fee_cents)::numeric * 0.10))) - (COALESCE(p.paid_cents, (0)::bigint))::numeric))::integer AS due_cents,
    (LEAST(COALESCE(t.deposit_cents, (0)::bigint), COALESCE(t.goods_cents, (0)::bigint)))::integer AS deposit_cents,
    (COALESCE(t.unpacked, (0)::bigint))::integer AS unpacked,
    i.invoices,
        CASE
            WHEN ((o.fulfilment = 'delivery'::text) AND (o.harvest_id IS NOT NULL)) THEN public.expected_delivery_on(o.farm_id, a.postcode, a.suburb, h.delivery_on, h.interstate_on)
            ELSE NULL::date
        END AS expected_on
   FROM ((((((((public.customer_order o
     JOIN public.customer c ON ((c.id = o.customer_id)))
     CROSS JOIN LATERAL ( SELECT ((o.fulfilment = 'delivery'::text) AND (COALESCE(o.ship_street, ''::text) = ''::text) AND (COALESCE(c.delivery_street, ''::text) <> ''::text)) AS theirs) d)
     CROSS JOIN LATERAL ( SELECT
                CASE
                    WHEN (COALESCE(o.ship_street, ''::text) <> ''::text) THEN o.ship_street
                    WHEN d.theirs THEN c.delivery_street
                    ELSE c.street
                END AS street,
                CASE
                    WHEN (COALESCE(o.ship_street, ''::text) <> ''::text) THEN o.ship_suburb
                    WHEN d.theirs THEN c.delivery_suburb
                    ELSE c.suburb
                END AS suburb,
                CASE
                    WHEN (COALESCE(o.ship_street, ''::text) <> ''::text) THEN o.ship_state
                    WHEN d.theirs THEN c.delivery_state
                    ELSE c.state
                END AS state,
                CASE
                    WHEN (COALESCE(o.ship_street, ''::text) <> ''::text) THEN o.ship_postcode
                    WHEN d.theirs THEN c.delivery_postcode
                    ELSE c.postcode
                END AS postcode) a)
     LEFT JOIN public.harvest h ON ((h.id = o.harvest_id)))
     LEFT JOIN public.farm_business fb ON ((fb.farm_id = o.farm_id)))
     LEFT JOIN LATERAL ( SELECT string_agg(((l.qty || ' × '::text) || l.description), ', '::text ORDER BY l.sort, l.created_at) AS items,
            sum(l.qty) FILTER (WHERE l.for_butcher) AS packs,
            sum(((l.qty)::numeric * l.size_kg)) AS kg,
            sum(l.actual_kg) AS actual_kg,
            sum((l.qty * l.cartons)) AS cartons,
            sum(((l.qty * l.unit_cents) - l.discount_cents)) AS goods_cents,
            sum(round((((((l.qty * l.unit_cents) - l.discount_cents))::numeric * l.gst_rate) / 100.0))) AS gst_cents,
            sum((l.qty * COALESCE(pr.deposit_cents, 0))) AS deposit_cents,
            count(*) FILTER (WHERE (l.for_butcher AND (NOT l.packed))) AS unpacked
           FROM ((public.order_line l
             LEFT JOIN public.product_option po ON ((po.id = l.product_option_id)))
             LEFT JOIN public.product pr ON ((pr.id = po.product_id)))
          WHERE (l.order_id = o.id)) t ON (true))
     LEFT JOIN LATERAL ( SELECT sum(p_1.amount_cents) AS paid_cents
           FROM public.order_payment p_1
          WHERE (p_1.order_id = o.id)) p ON (true))
     LEFT JOIN LATERAL ( SELECT string_agg((i_1.invoice_no)::text, ', '::text ORDER BY i_1.invoice_no) AS invoices
           FROM public.invoice i_1
          WHERE ((i_1.order_id = o.id) AND (NOT i_1.void))) i ON (true));


--
-- Name: v_customer; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_customer WITH (security_invoker='on') AS
 SELECT c.id,
    c.farm_id,
    c.name,
    c.company,
    c.email,
    c.phone,
    c.alt_phone,
    c.street,
    c.suburb,
    c.state,
    c.postcode,
    c.country,
    c.abn,
    c.note,
    c.source,
    c.created_at,
    (COALESCE(s.orders, (0)::bigint))::integer AS orders,
    s.last_order_on,
    (COALESCE(s.total_cents, (0)::bigint))::integer AS total_cents,
    (COALESCE(s.due_cents, (0)::bigint))::integer AS due_cents,
    c.delivery_name,
    c.delivery_phone,
    c.delivery_street,
    c.delivery_suburb,
    c.delivery_state,
    c.delivery_postcode,
    c.delivery_type
   FROM (public.customer c
     LEFT JOIN LATERAL ( SELECT count(*) AS orders,
            max(o.placed_on) AS last_order_on,
            sum(o.total_cents) AS total_cents,
            sum(o.due_cents) AS due_cents
           FROM public.v_order o
          WHERE ((o.customer_id = c.id) AND (o.status <> 'cancelled'::text))) s ON (true));


--
-- Name: v_dam_fertility; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_dam_fertility WITH (security_invoker='on') AS
 SELECT d.id AS dam_id,
    d.stock_code,
    d.name,
    count(j.id) AS joinings,
    count(*) FILTER (WHERE (j.outcome = ANY (ARRAY['in_calf'::public.joining_outcome_t, 'calved'::public.joining_outcome_t]))) AS held,
    count(*) FILTER (WHERE (j.outcome = 'empty'::public.joining_outcome_t)) AS empty,
    max(j.season) FILTER (WHERE (j.outcome = 'empty'::public.joining_outcome_t)) AS last_empty,
        CASE
            WHEN (count(*) FILTER (WHERE ((j.outcome)::text <> ALL (ARRAY['unknown'::text, 'closed'::text]))) > 0) THEN round(((100.0 * (count(*) FILTER (WHERE (j.outcome = ANY (ARRAY['in_calf'::public.joining_outcome_t, 'calved'::public.joining_outcome_t]))))::numeric) / (count(*) FILTER (WHERE ((j.outcome)::text <> ALL (ARRAY['unknown'::text, 'closed'::text]))))::numeric))
            ELSE NULL::numeric
        END AS pct_held
   FROM (public.animal d
     JOIN public.joining j ON ((j.dam_id = d.id)))
  GROUP BY d.id, d.stock_code, d.name;


--
-- Name: v_delivery_postcode; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_delivery_postcode WITH (security_invoker='on') AS
 SELECT farm_id,
    carrier,
    postcode,
    min(region) AS region,
    string_agg(DISTINCT zone, ' / '::text) AS zone,
    string_agg(DISTINCT suburb, ', '::text) AS suburbs,
    bool_or(mon) AS mon,
    bool_or(tue) AS tue,
    bool_or(wed) AS wed,
    bool_or(thu) AS thu,
    bool_or(fri) AS fri,
    bool_or(sat) AS sat,
    string_agg(DISTINCT note, '; '::text) AS note
   FROM public.delivery_zone
  GROUP BY farm_id, carrier, postcode;


--
-- Name: v_due_date_check; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_due_date_check WITH (security_invoker='on') AS
 SELECT id,
    joined_on,
    gestation_days,
    due_on AS due_on_recorded,
    (joined_on + gestation_days) AS due_on_calculated,
    ((joined_on + gestation_days) - due_on) AS drift
   FROM public.joining j
  WHERE ((joined_on IS NOT NULL) AND (gestation_days IS NOT NULL) AND (due_on IS NOT NULL) AND (due_on <> (joined_on + gestation_days)))
  ORDER BY joined_on;


--
-- Name: v_farm_public; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_farm_public AS
 SELECT slug,
    name,
    logo_url,
    hostname
   FROM public.farm;


--
-- Name: v_feed_event; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_feed_event WITH (security_invoker='on') AS
 SELECT fe.id,
    fe.fed_on,
    fe.ended_on,
    fe.amount,
    fe.qty,
    fe.method,
    fe.notes,
    fe.feed_source_id,
    fe.ration,
    COALESCE(fs.feedstuff, fe.ration) AS feedstuff,
    fs.feed_type,
    fs.batch_ref,
    fs.origin,
    fs.cvd_ref,
    fs.ram_free,
    fs.home_grown,
    fs.unit,
    fe.paddock_id,
    p.name AS paddock_name,
    p.colour AS paddock_colour,
    u.display_name AS fed_by,
    (( SELECT count(*) AS count
           FROM public.feed_event_animal fa
          WHERE (fa.feed_event_id = fe.id)) +
        CASE
            WHEN (fe.paddock_id IS NULL) THEN (0)::bigint
            ELSE ( SELECT count(*) AS count
               FROM public.paddock_stay s
              WHERE ((s.paddock_id = fe.paddock_id) AND (s.moved_in <= fe.fed_on) AND ((s.moved_out IS NULL) OR (s.moved_out >= fe.fed_on))))
        END) AS head,
    ( SELECT count(*) AS count
           FROM public.record_change_log l
          WHERE ((l.table_name = 'feed_event'::text) AND (l.row_id = fe.id))) AS edits
   FROM (((public.feed_event fe
     LEFT JOIN public.feed_source fs ON ((fs.id = fe.feed_source_id)))
     LEFT JOIN public.paddock p ON ((p.id = fe.paddock_id)))
     LEFT JOIN public.farm_user u ON ((u.id = fe.recorded_by)));


--
-- Name: v_feed_store; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_feed_store WITH (security_invoker='on') AS
 WITH used AS (
         SELECT feed_event.feed_source_id,
            COALESCE(sum(feed_event.qty), (0)::numeric) AS qty_out,
            count(*) AS feed_outs,
            max(feed_event.fed_on) AS last_fed
           FROM public.feed_event
          WHERE (feed_event.feed_source_id IS NOT NULL)
          GROUP BY feed_event.feed_source_id
        ), adj AS (
         SELECT feed_adjustment.feed_source_id,
            COALESCE(sum(feed_adjustment.qty_delta), (0)::numeric) AS qty_adj,
            count(*) AS adjustments
           FROM public.feed_adjustment
          GROUP BY feed_adjustment.feed_source_id
        )
 SELECT fs.id,
    fs.feedstuff,
    fs.feed_type,
    fs.batch_ref,
    fs.received_on,
    fs.quantity,
    fs.unit,
    fs.amount,
    fs.origin,
    fs.home_grown,
    fs.cvd_ref,
    fs.residue_cert,
    fs.ram_free,
    fs.storage,
    fs.signed_by,
    fs.exhausted_on,
    fs.notes,
    COALESCE(u.qty_out, (0)::numeric) AS used,
    COALESCE(a.qty_adj, (0)::numeric) AS adjusted,
    COALESCE(u.feed_outs, (0)::bigint) AS feed_outs,
    COALESCE(a.adjustments, (0)::bigint) AS adjustments,
    u.last_fed,
        CASE
            WHEN (fs.quantity IS NOT NULL) THEN round(((fs.quantity + COALESCE(a.qty_adj, (0)::numeric)) - COALESCE(u.qty_out, (0)::numeric)), 2)
            ELSE NULL::numeric
        END AS remaining,
        CASE
            WHEN ((fs.quantity IS NOT NULL) AND ((fs.quantity + COALESCE(a.qty_adj, (0)::numeric)) > (0)::numeric)) THEN round((((100)::numeric * ((fs.quantity + COALESCE(a.qty_adj, (0)::numeric)) - COALESCE(u.qty_out, (0)::numeric))) / (fs.quantity + COALESCE(a.qty_adj, (0)::numeric))))
            ELSE NULL::numeric
        END AS pct_left
   FROM ((public.feed_source fs
     LEFT JOIN used u ON ((u.feed_source_id = fs.id)))
     LEFT JOIN adj a ON ((a.feed_source_id = fs.id)));


--
-- Name: v_feed_unmapped; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_feed_unmapped WITH (security_invoker='on') AS
 SELECT fe.fed_on,
    COALESCE(fs.feedstuff, fe.ration) AS feedstuff,
    r.stock_code,
    COALESCE(r.note, 'not in the herd'::text) AS why,
    fe.id AS feed_event_id
   FROM ((public.feed_event_ref r
     JOIN public.feed_event fe ON ((fe.id = r.feed_event_id)))
     LEFT JOIN public.feed_source fs ON ((fs.id = fe.feed_source_id)))
  WHERE (NOT (EXISTS ( SELECT 1
           FROM public.animal a
          WHERE ((a.stock_code = r.stock_code) AND (a.origin <> 'reference'::public.origin_t)))))
  ORDER BY fe.fed_on, r.stock_code;


--
-- Name: v_harvest; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_harvest WITH (security_invoker='on') AS
 SELECT h.id,
    h.farm_id,
    h.code,
    h.kind,
    h.title,
    h.harvest_on,
    h.butcher_on,
    h.pickup_on,
    h.delivery_on,
    h.interstate_on,
    h.interstate_note,
    h.butcher_name,
    h.pickup_place,
    h.pickup_hours,
    h.status,
    h.butcher_released_at,
    h.head,
    h.live_kg,
    h.carcass_kg,
    h.retail_ratio,
    h.capacity_kg,
    h.kill_fee_cents,
    h.butcher_rate_cents,
    h.carton_fee_cents,
    h.other_cost_cents,
    h.remaining_sheet,
    h.butcher_note,
    h.note,
    h.created_at,
    COALESCE(h.capacity_kg, round((h.carcass_kg * h.retail_ratio))) AS for_sale_kg,
    (COALESCE(s.orders, (0)::bigint))::integer AS orders,
    (COALESCE(s.packs, (0)::bigint))::integer AS packs,
    COALESCE(s.kg, (0)::numeric) AS sold_kg,
    (COALESCE(s.cartons, (0)::bigint))::integer AS cartons,
    (COALESCE(s.deliveries, (0)::bigint))::integer AS deliveries,
    (COALESCE(s.total_cents, (0)::bigint))::integer AS total_cents,
    (COALESCE(s.paid_cents, (0)::bigint))::integer AS paid_cents,
    (COALESCE(s.delivery_fee_cents, (0)::bigint))::integer AS delivery_fee_cents,
    (((((COALESCE((h.kill_fee_cents * h.head), 0))::numeric + round(((COALESCE(h.butcher_rate_cents, 0))::numeric * COALESCE(h.carcass_kg, (0)::numeric)))) + ((COALESCE(h.carton_fee_cents, 0) * COALESCE(s.cartons, (0)::bigint)))::numeric) + (COALESCE(h.other_cost_cents, 0))::numeric))::integer AS cost_cents
   FROM (public.harvest h
     LEFT JOIN LATERAL ( SELECT count(*) AS orders,
            sum(o.packs) AS packs,
            sum(o.kg) AS kg,
            sum(o.cartons) AS cartons,
            count(*) FILTER (WHERE (o.fulfilment = 'delivery'::text)) AS deliveries,
            sum(o.total_cents) AS total_cents,
            sum(o.paid_cents) AS paid_cents,
            sum(o.delivery_fee_cents) AS delivery_fee_cents
           FROM public.v_order o
          WHERE ((o.harvest_id = h.id) AND (o.status <> 'cancelled'::text))) s ON (true));


--
-- Name: v_harvest_balance; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_harvest_balance WITH (security_invoker='on') AS
 SELECT h.id,
    h.farm_id,
    h.code,
    h.kind,
    h.status,
    h.head,
        CASE
            WHEN (h.kind = 'lamb'::text) THEN 2
            ELSE NULL::integer
        END AS per_head,
    bk.box_kg,
    x.boxes,
    (COALESCE(s.boxes, (0)::bigint))::integer AS boxes_sold,
    ((x.boxes - COALESCE(s.boxes, (0)::bigint)))::integer AS boxes_left,
    h.boxes_for_sale
   FROM (((public.harvest h
     LEFT JOIN LATERAL ( SELECT min((o.size_kg / (GREATEST(o.cartons, 1))::numeric)) AS box_kg
           FROM (public.product_option o
             JOIN public.product p ON ((p.id = o.product_id)))
          WHERE ((p.farm_id = h.farm_id) AND (p.kind = h.kind) AND p.from_harvest AND p.active AND o.active AND (o.size_kg > (0)::numeric))) bk ON (true))
     CROSS JOIN LATERAL ( SELECT COALESCE(h.boxes_for_sale,
                CASE
                    WHEN (h.kind = 'lamb'::text) THEN (h.head * 2)
                    ELSE NULL::integer
                END, (floor((COALESCE(h.capacity_kg, (h.carcass_kg * h.retail_ratio)) / bk.box_kg)))::integer) AS boxes) x)
     LEFT JOIN LATERAL ( SELECT sum((l.qty * GREATEST(l.cartons, 1))) AS boxes
           FROM (public.order_line l
             JOIN public.customer_order o ON ((o.id = l.order_id)))
          WHERE ((o.harvest_id = h.id) AND (o.status <> 'cancelled'::text) AND l.for_butcher)) s ON (true));


--
-- Name: v_invoice; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_invoice WITH (security_invoker='on') AS
 SELECT i.id,
    i.farm_id,
    i.invoice_no,
    i.order_id,
    i.customer_id,
    i.issued_on,
    i.due_on,
    i.bill_to,
    i.ship_to,
    i.ship_on,
    i.ship_via,
    i.tracking,
    i.note,
    i.sent_on,
    i.void,
    i.created_at,
    c.name AS customer_name,
    c.email AS customer_email,
    public.order_ref(fb.order_prefix, o.order_no) AS order_ref,
    (COALESCE(t.subtotal_cents, (0)::numeric))::integer AS subtotal_cents,
    (COALESCE(t.shipping_cents, (0)::numeric))::integer AS shipping_cents,
    (COALESCE(t.gst_cents, (0)::numeric))::integer AS gst_cents,
    (((COALESCE(t.subtotal_cents, (0)::numeric) + COALESCE(t.shipping_cents, (0)::numeric)) + COALESCE(t.gst_cents, (0)::numeric)))::integer AS total_cents,
    (COALESCE(t.net_free_cents, (0)::numeric))::integer AS net_free_cents,
    (COALESCE(t.net_taxed_cents, (0)::numeric))::integer AS net_taxed_cents,
    (COALESCE(p.paid_cents, (0)::bigint))::integer AS paid_cents,
    (GREATEST((((COALESCE(t.subtotal_cents, (0)::numeric) + COALESCE(t.shipping_cents, (0)::numeric)) + COALESCE(t.gst_cents, (0)::numeric)) - (COALESCE(p.paid_cents, (0)::bigint))::numeric), (0)::numeric))::integer AS due_cents,
    o.status AS order_status,
        CASE
            WHEN x.deposit THEN 'deposit'::text
            ELSE 'full'::text
        END AS stage,
    (LEAST((dp.cents)::numeric, x.total))::integer AS deposit_cents,
    (
        CASE
            WHEN x.deposit THEN GREATEST((LEAST((dp.cents)::numeric, x.total) - (x.paid)::numeric), (0)::numeric)
            ELSE GREATEST((x.total - (x.paid)::numeric), (0)::numeric)
        END)::integer AS due_now_cents,
    (
        CASE
            WHEN x.deposit THEN (GREATEST((x.total - (x.paid)::numeric), (0)::numeric) - GREATEST((LEAST((dp.cents)::numeric, x.total) - (x.paid)::numeric), (0)::numeric))
            ELSE (0)::numeric
        END)::integer AS due_later_cents,
    ((o.fulfilment = 'delivery'::text) AND (COALESCE(t.shipping_cents, (0)::numeric) = (0)::numeric)) AS delivery_pending
   FROM (((((((public.invoice i
     JOIN public.customer c ON ((c.id = i.customer_id)))
     JOIN public.customer_order o ON ((o.id = i.order_id)))
     LEFT JOIN public.farm_business fb ON ((fb.farm_id = i.farm_id)))
     LEFT JOIN LATERAL ( SELECT sum(round((l.qty * (l.rate_cents)::numeric))) FILTER (WHERE (NOT l.shipping)) AS subtotal_cents,
            sum(round((l.qty * (l.rate_cents)::numeric))) FILTER (WHERE l.shipping) AS shipping_cents,
            sum(round(((round((l.qty * (l.rate_cents)::numeric)) * l.gst_rate) / 100.0))) AS gst_cents,
            sum(round((l.qty * (l.rate_cents)::numeric))) FILTER (WHERE (l.gst_rate = (0)::numeric)) AS net_free_cents,
            sum(round((l.qty * (l.rate_cents)::numeric))) FILTER (WHERE (l.gst_rate > (0)::numeric)) AS net_taxed_cents
           FROM public.invoice_line l
          WHERE (l.invoice_id = i.id)) t ON (true))
     LEFT JOIN LATERAL ( SELECT sum(p_1.amount_cents) AS paid_cents
           FROM public.order_payment p_1
          WHERE (p_1.order_id = i.order_id)) p ON (true))
     LEFT JOIN LATERAL ( SELECT COALESCE(sum((l.qty * COALESCE(pr.deposit_cents, 0))), (0)::bigint) AS cents
           FROM ((public.order_line l
             LEFT JOIN public.product_option po ON ((po.id = l.product_option_id)))
             LEFT JOIN public.product pr ON ((pr.id = po.product_id)))
          WHERE (l.order_id = i.order_id)) dp ON (true))
     CROSS JOIN LATERAL ( SELECT ((COALESCE(t.subtotal_cents, (0)::numeric) + COALESCE(t.shipping_cents, (0)::numeric)) + COALESCE(t.gst_cents, (0)::numeric)) AS total,
            COALESCE(p.paid_cents, (0)::bigint) AS paid,
            ((o.status <> ALL (ARRAY['out_for_delivery'::text, 'complete'::text])) AND (dp.cents > 0)) AS deposit) x);


--
-- Name: v_joining_performance; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_joining_performance WITH (security_invoker='on') AS
 SELECT COALESCE(s.name, 'Sire not recorded'::text) AS sire,
    j.season,
    count(*) AS joinings,
    count(*) FILTER (WHERE (j.outcome = ANY (ARRAY['in_calf'::public.joining_outcome_t, 'calved'::public.joining_outcome_t]))) AS held,
    count(*) FILTER (WHERE (j.outcome = 'empty'::public.joining_outcome_t)) AS empty,
    count(*) FILTER (WHERE (j.outcome = ANY (ARRAY['aborted'::public.joining_outcome_t, 'lost'::public.joining_outcome_t]))) AS lost,
    count(*) FILTER (WHERE ((j.outcome)::text = ANY (ARRAY['unknown'::text, 'closed'::text]))) AS untested,
        CASE
            WHEN (count(*) FILTER (WHERE ((j.outcome)::text <> ALL (ARRAY['unknown'::text, 'closed'::text]))) > 0) THEN round(((100.0 * (count(*) FILTER (WHERE (j.outcome = ANY (ARRAY['in_calf'::public.joining_outcome_t, 'calved'::public.joining_outcome_t]))))::numeric) / (count(*) FILTER (WHERE ((j.outcome)::text <> ALL (ARRAY['unknown'::text, 'closed'::text]))))::numeric))
            ELSE NULL::numeric
        END AS pct_held
   FROM (public.joining j
     LEFT JOIN public.animal s ON ((s.id = j.sire_id)))
  GROUP BY COALESCE(s.name, 'Sire not recorded'::text), j.season;


--
-- Name: v_joining_result; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_joining_result WITH (security_invoker='on') AS
 SELECT j.id,
    j.dam_id,
    d.stock_code AS dam_code,
    d.name AS dam_name,
    j.method,
    j.sire_id,
    COALESCE(s.name, sem.sire_name) AS sire_name,
    j.ai_semen_id,
    sem.straw_code,
    sem.tank,
    j.paddock_id,
    p.name AS paddock_name,
    j.season,
    j.cycle,
    j.attempt,
    j.joined_on,
    j.bull_out,
    j.tested_on,
    j.gestation_days,
    j.due_on,
    j.confidence,
    j.outcome,
    j.notes,
    c.calved_on,
    c.outcome AS calving_outcome,
    calf.stock_code AS calf_code,
    ( SELECT count(*) AS count
           FROM public.record_change_log l
          WHERE ((l.table_name = 'joining'::text) AND (l.row_id = j.id))) AS edits,
    d.property_id,
    dpr.pic,
    d.species
   FROM (((((((public.joining j
     JOIN public.animal d ON ((d.id = j.dam_id)))
     LEFT JOIN public.property dpr ON ((dpr.id = d.property_id)))
     LEFT JOIN public.animal s ON ((s.id = j.sire_id)))
     LEFT JOIN public.ai_semen sem ON ((sem.id = j.ai_semen_id)))
     LEFT JOIN public.paddock p ON ((p.id = j.paddock_id)))
     LEFT JOIN public.calving c ON ((c.joining_id = j.id)))
     LEFT JOIN public.animal calf ON ((calf.id = c.calf_id)));


--
-- Name: v_mail; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_mail WITH (security_invoker='on') AS
 SELECT m.id,
    m.farm_id,
    m.kind,
    m.order_id,
    m.invoice_id,
    m.to_email,
    m.to_name,
    m.subject,
    m.status,
    m.error,
    m.attempts,
    m.created_at,
    m.sent_at,
    m.body_text,
    public.order_ref(fb.order_prefix, o.order_no) AS order_ref,
    i.invoice_no,
    m.campaign_id
   FROM (((public.mail m
     LEFT JOIN public.customer_order o ON ((o.id = m.order_id)))
     LEFT JOIN public.invoice i ON ((i.id = m.invoice_id)))
     LEFT JOIN public.farm_business fb ON ((fb.farm_id = m.farm_id)));


--
-- Name: v_me; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_me WITH (security_invoker='on') AS
 SELECT m.user_id AS id,
    u.display_name,
    u.phone,
    m.role,
    m.active,
    m.farm_id,
    f.slug,
    f.name AS farm_name,
    f.address AS farm_address,
    f.logo_url,
    f.timezone,
    f.lat,
    f.lng
   FROM ((public.farm_member m
     JOIN public.farm_user u ON ((u.id = m.user_id)))
     JOIN public.farm f ON ((f.id = m.farm_id)))
  WHERE ((m.user_id = auth.uid()) AND (m.farm_id = public.current_farm()));


--
-- Name: v_my_farms; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_my_farms WITH (security_invoker='on') AS
 SELECT f.id AS farm_id,
    f.slug,
    f.name,
    f.logo_url,
    m.role,
    (f.id = public.current_farm()) AS is_current
   FROM (public.farm_member m
     JOIN public.farm f ON ((f.id = m.farm_id)))
  WHERE ((m.user_id = auth.uid()) AND m.active)
  ORDER BY f.name;


--
-- Name: v_paddock_all; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_paddock_all WITH (security_invoker='on') AS
 SELECT id,
    name,
    code,
    colour,
    area_ha,
    retired_on,
    retired_reason,
    (created_at)::date AS opened_on,
    ( SELECT string_agg(pp.name, ', '::text) AS string_agg
           FROM (public.paddock_lineage l
             JOIN public.paddock pp ON ((pp.id = l.parent_id)))
          WHERE (l.child_id = p.id)) AS replaced,
    ( SELECT string_agg(cp.name, ', '::text) AS string_agg
           FROM (public.paddock_lineage l
             JOIN public.paddock cp ON ((cp.id = l.child_id)))
          WHERE (l.parent_id = p.id)) AS became
   FROM public.paddock p;


--
-- Name: v_paddock_current; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_paddock_current AS
SELECT
    NULL::uuid AS id,
    NULL::text AS name,
    NULL::text AS code,
    NULL::text AS colour,
    NULL::jsonb AS geometry,
    NULL::numeric(8,2) AS area_ha,
    NULL::text AS notes,
    NULL::integer AS sort_order,
    NULL::date AS retired_on,
    NULL::bigint AS head,
    NULL::numeric AS head_per_ha,
    NULL::date AS grazing_since,
    NULL::boolean AS has_history;


--
-- Name: v_paddock_withhold; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_paddock_withhold WITH (security_invoker='on') AS
 WITH binding AS (
         SELECT pk.paddock_id,
            se.applied_on,
            sp.product_name,
            (se.applied_on + sp.graze_withhold_days) AS clears_on,
            (sp.graze_withhold_days IS NULL) AS unknown
           FROM ((public.spray_event se
             JOIN public.spray_paddock pk ON ((pk.spray_event_id = se.id)))
             JOIN public.spray_product sp ON ((sp.spray_event_id = se.id)))
          WHERE (((se.applied_on + sp.graze_withhold_days) > public.farm_today()) OR ((sp.graze_withhold_days IS NULL) AND (se.applied_on > (public.farm_today() - 60))))
        )
 SELECT b.paddock_id,
    p.name AS paddock_name,
    max(b.applied_on) AS last_sprayed,
    max(b.clears_on) AS safe_to_graze,
    bool_or(b.unknown) AS withhold_unknown,
    string_agg(DISTINCT b.product_name, ', '::text) AS products
   FROM (binding b
     JOIN public.paddock p ON ((p.id = b.paddock_id)))
  GROUP BY b.paddock_id, p.name;


--
-- Name: v_planned_joining; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_planned_joining WITH (security_invoker='on') AS
 SELECT pj.id,
    pj.dam_id,
    d.stock_code AS dam_code,
    d.name AS dam_name,
    d.species,
    pj.method,
    pj.sire_id,
    COALESCE(s.name, s.stock_code, sem.sire_name) AS sire_name,
    pj.ai_semen_id,
    sem.straw_code,
    sem.tank,
    pj.paddock_id,
    p.name AS paddock_name,
    pj.season,
    pj.cycle,
    pj.planned_on,
    pj.gestation_days AS nominated_days,
    COALESCE((pj.gestation_days)::integer, (d.gestation_days)::integer,
        CASE
            WHEN (d.species = 'sheep'::public.species_t) THEN 145
            ELSE 285
        END) AS gestation_used,
    (pj.planned_on + COALESCE((pj.gestation_days)::integer, (d.gestation_days)::integer,
        CASE
            WHEN (d.species = 'sheep'::public.species_t) THEN 145
            ELSE 285
        END)) AS forecast_on,
    pj.notes,
    pj.joining_id,
    pj.cancelled_on,
        CASE
            WHEN (pj.cancelled_on IS NOT NULL) THEN 'cancelled'::text
            WHEN (pj.joining_id IS NOT NULL) THEN 'joined'::text
            ELSE 'open'::text
        END AS status,
    pj.created_at,
    pj.created_by,
    pj.attempt
   FROM ((((public.planned_joining pj
     JOIN public.animal d ON ((d.id = pj.dam_id)))
     LEFT JOIN public.animal s ON ((s.id = pj.sire_id)))
     LEFT JOIN public.ai_semen sem ON ((sem.id = pj.ai_semen_id)))
     LEFT JOIN public.paddock p ON ((p.id = pj.paddock_id)));


--
-- Name: v_record_history; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_record_history WITH (security_invoker='on') AS
 SELECT l.id,
    l.table_name,
    l.row_id,
    l.action,
    l.changed_at,
    COALESCE(u.display_name, 'unknown'::text) AS changed_by,
        CASE
            WHEN (l.action = 'delete'::text) THEN 'record deleted'::text
            ELSE ( SELECT string_agg(format('%s: %s → %s'::text, k.k, COALESCE((l.old_row ->> k.k), '(blank)'::text), COALESCE((l.new_row ->> k.k), '(blank)'::text)), '; '::text ORDER BY k.k) AS string_agg
               FROM jsonb_object_keys(l.new_row) k(k)
              WHERE (((l.old_row -> k.k) IS DISTINCT FROM (l.new_row -> k.k)) AND (k.k <> ALL (ARRAY['created_at'::text, 'recorded_by'::text]))))
        END AS summary,
    l.old_row
   FROM (public.record_change_log l
     LEFT JOIN public.farm_user u ON ((u.id = l.changed_by)));


--
-- Name: v_shearing; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_shearing AS
SELECT
    NULL::uuid AS id,
    NULL::date AS shorn_on,
    NULL::public.shearing_kind_t AS kind,
    NULL::text AS description,
    NULL::text AS contractor,
    NULL::numeric(6,2) AS bales,
    NULL::numeric(4,1) AS micron,
    NULL::text AS notes,
    NULL::bigint AS head,
    NULL::text AS tags,
    NULL::bigint AS edits;


--
-- Name: v_spray_report; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_spray_report WITH (security_invoker='on') AS
 SELECT se.id AS event_id,
    sp.id AS product_id,
    pk.paddock_id,
    se.applied_on,
    p.name AS paddock_name,
    p.colour AS paddock_colour,
    p.name AS place,
    pk.location_note,
    p.area_ha AS paddock_area_ha,
    pk.area_ha,
    se.crop_treated,
    se.water_rate_l_ha,
    se.method,
    se.wind_direction,
    se.wind_speed_kmh,
    se.applied_by,
    se.applied_by_contact,
    COALESCE(se.applied_by, u.display_name) AS applied_by_shown,
    COALESCE(se.applied_by_contact, u.phone) AS contact_shown,
    se.notes AS event_notes,
    ( SELECT count(*) AS count
           FROM public.spray_paddock x
          WHERE (x.spray_event_id = se.id)) AS paddocks_on_pass,
    sp.product_name,
    sp.active_ingredient,
    sp.chemical_rate,
    sp.batch_number,
    sp.graze_withhold_days,
    sp.harvest_withhold_days,
    sp.esi_days,
    sp.notes AS product_notes,
    (se.applied_on + sp.graze_withhold_days) AS safe_to_graze,
    (se.applied_on + sp.harvest_withhold_days) AS safe_to_harvest,
    ((se.applied_on + sp.graze_withhold_days) > public.farm_today()) AS graze_withheld,
    ( SELECT count(*) AS count
           FROM public.record_change_log l
          WHERE ((l.table_name = 'spray_event'::text) AND (l.row_id = se.id))) AS event_edits,
    ( SELECT count(*) AS count
           FROM public.record_change_log l
          WHERE ((l.table_name = 'spray_product'::text) AND (l.row_id = sp.id))) AS product_edits
   FROM ((((public.spray_event se
     LEFT JOIN public.spray_paddock pk ON ((pk.spray_event_id = se.id)))
     LEFT JOIN public.paddock p ON ((p.id = pk.paddock_id)))
     LEFT JOIN public.spray_product sp ON ((sp.spray_event_id = se.id)))
     LEFT JOIN public.farm_user u ON ((u.id = se.recorded_by)));


--
-- Name: v_stock_entry; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_stock_entry WITH (security_invoker='on') AS
 SELECT id AS animal_id,
    stock_code,
    origin,
    COALESCE(( SELECT min(s.effective_on) AS min
           FROM public.animal_status s
          WHERE (s.animal_id = a.id)), purchased_on, dob) AS entered_on
   FROM public.animal a
  WHERE (origin <> 'reference'::public.origin_t);


--
-- Name: v_stock_exit; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_stock_exit WITH (security_invoker='on') AS
 WITH gone AS (
         SELECT DISTINCT ON (s.animal_id) s.animal_id,
            s.effective_on,
            s.life_state
           FROM public.animal_status s
          WHERE (s.life_state <> 'alive'::public.life_state_t)
          ORDER BY s.animal_id, s.effective_on
        )
 SELECT g.animal_id,
    a.stock_code,
    g.effective_on,
    g.life_state,
    c.destination_kind,
    (c.id IS NOT NULL) AS consigned,
        CASE
            WHEN (g.life_state = 'sold'::public.life_state_t) THEN 'sale'::text
            WHEN (g.life_state = 'died'::public.life_state_t) THEN 'death'::text
            WHEN (c.destination_kind = ANY (ARRAY['abattoir'::public.destination_t, 'saleyard'::public.destination_t, 'agent'::public.destination_t, 'other'::public.destination_t])) THEN 'sale'::text
            ELSE 'ration'::text
        END AS exit_kind
   FROM ((gone g
     JOIN public.animal a ON (((a.id = g.animal_id) AND (a.origin <> 'reference'::public.origin_t))))
     LEFT JOIN LATERAL ( SELECT c_1.id,
            c_1.destination_kind
           FROM (public.consignment_animal ca
             JOIN public.consignment c_1 ON (((c_1.id = ca.consignment_id) AND (c_1.direction = 'out'::public.consign_dir_t))))
          WHERE ((ca.animal_id = g.animal_id) AND ((c_1.consigned_on >= (g.effective_on - 30)) AND (c_1.consigned_on <= (g.effective_on + 30))))
          ORDER BY c_1.consigned_on
         LIMIT 1) c ON (true));


--
-- Name: VIEW v_stock_exit; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON VIEW public.v_stock_exit IS 'One row per animal that left the herd, with sale/death/ration inferred. Rations are a guess until life_state can say so.';


--
-- Name: v_stock_year_animal; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_stock_year_animal WITH (security_invoker='on') AS
 WITH span AS (
         SELECT LEAST(COALESCE(( SELECT min(animal_status.effective_on) AS min
                   FROM public.animal_status), CURRENT_DATE), COALESCE(( SELECT min(animal.dob) AS min
                   FROM public.animal
                  WHERE (animal.origin <> 'reference'::public.origin_t)), CURRENT_DATE)) AS d0,
            GREATEST(COALESCE(( SELECT max(animal_status.effective_on) AS max
                   FROM public.animal_status), CURRENT_DATE), CURRENT_DATE) AS d1
        ), years AS (
         SELECT fy.fy,
            make_date((fy.fy - 1), 7, 1) AS fy_start,
            make_date(fy.fy, 6, 30) AS fy_end
           FROM span,
            LATERAL generate_series(((EXTRACT(year FROM span.d0))::integer +
                CASE
                    WHEN (EXTRACT(month FROM span.d0) >= (7)::numeric) THEN 1
                    ELSE 0
                END), ((EXTRACT(year FROM span.d1))::integer +
                CASE
                    WHEN (EXTRACT(month FROM span.d1) >= (7)::numeric) THEN 1
                    ELSE 0
                END)) fy(fy)
        ), opening AS (
         SELECT y.fy,
            y.fy_start,
            y.fy_end,
            'opening'::text AS bucket,
            a.id AS animal_id,
            s.effective_on AS on_date,
            s.class,
            NULL::text AS detail
           FROM ((years y
             CROSS JOIN public.animal a)
             JOIN LATERAL ( SELECT animal_status.effective_on,
                    animal_status.life_state,
                    animal_status.class
                   FROM public.animal_status
                  WHERE ((animal_status.animal_id = a.id) AND (animal_status.effective_on < y.fy_start))
                  ORDER BY animal_status.effective_on DESC
                 LIMIT 1) s ON (true))
          WHERE ((a.origin <> 'reference'::public.origin_t) AND (s.life_state = 'alive'::public.life_state_t))
        ), closing AS (
         SELECT y.fy,
            y.fy_start,
            y.fy_end,
            'closing'::text AS text,
            a.id,
            s.effective_on,
            s.class,
            NULL::text AS text
           FROM ((years y
             CROSS JOIN public.animal a)
             JOIN LATERAL ( SELECT animal_status.effective_on,
                    animal_status.life_state,
                    animal_status.class
                   FROM public.animal_status
                  WHERE ((animal_status.animal_id = a.id) AND (animal_status.effective_on <= y.fy_end))
                  ORDER BY animal_status.effective_on DESC
                 LIMIT 1) s ON (true))
          WHERE ((a.origin <> 'reference'::public.origin_t) AND (s.life_state = 'alive'::public.life_state_t))
        ), entries AS (
         SELECT y.fy,
            y.fy_start,
            y.fy_end,
                CASE
                    WHEN (e.origin = 'purchased'::public.origin_t) THEN 'purchases'::text
                    ELSE 'natural_increase'::text
                END AS "case",
            e.animal_id,
            e.entered_on,
            NULL::public.animal_class_t AS animal_class_t,
            (e.origin)::text AS origin
           FROM (years y
             JOIN public.v_stock_entry e ON (((e.entered_on >= y.fy_start) AND (e.entered_on <= y.fy_end))))
        ), exits AS (
         SELECT y.fy,
            y.fy_start,
            y.fy_end,
                CASE x.exit_kind
                    WHEN 'sale'::text THEN 'sales'::text
                    WHEN 'death'::text THEN 'deaths'::text
                    ELSE 'rations'::text
                END AS "case",
            x.animal_id,
            x.effective_on,
            NULL::public.animal_class_t AS animal_class_t,
            COALESCE((x.destination_kind)::text, (x.life_state)::text) AS "coalesce"
           FROM (years y
             JOIN public.v_stock_exit x ON (((x.effective_on >= y.fy_start) AND (x.effective_on <= y.fy_end))))
        )
 SELECT u.fy,
    (((u.fy - 1) || '-'::text) || "right"((u.fy)::text, 2)) AS fy_label,
    u.fy_start,
    u.fy_end,
    u.bucket,
    u.animal_id,
    an.stock_code,
    an.name,
    an.sex,
    an.breed,
    an.dob,
    u.on_date,
    COALESCE((u.class)::text, 'unclassed'::text) AS class,
    u.detail,
    an.property_id,
    pr.pic,
    an.species
   FROM ((( SELECT opening.fy,
            opening.fy_start,
            opening.fy_end,
            opening.bucket,
            opening.animal_id,
            opening.on_date,
            opening.class,
            opening.detail
           FROM opening
        UNION ALL
         SELECT closing.fy,
            closing.fy_start,
            closing.fy_end,
            closing.text,
            closing.id,
            closing.effective_on,
            closing.class,
            closing.text_1 AS text
           FROM closing closing(fy, fy_start, fy_end, text, id, effective_on, class, text_1)
        UNION ALL
         SELECT entries.fy,
            entries.fy_start,
            entries.fy_end,
            entries."case",
            entries.animal_id,
            entries.entered_on,
            entries.animal_class_t,
            entries.origin
           FROM entries
        UNION ALL
         SELECT exits.fy,
            exits.fy_start,
            exits.fy_end,
            exits."case",
            exits.animal_id,
            exits.effective_on,
            exits.animal_class_t,
            exits."coalesce"
           FROM exits) u
     JOIN public.animal an ON ((an.id = u.animal_id)))
     LEFT JOIN public.property pr ON ((pr.id = an.property_id)));


--
-- Name: v_stock_year; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_stock_year WITH (security_invoker='on') AS
 SELECT fy,
    fy_label,
    fy_start,
    fy_end,
    species,
    (count(*) FILTER (WHERE (bucket = 'opening'::text)))::integer AS opening,
    (count(*) FILTER (WHERE (bucket = 'purchases'::text)))::integer AS purchases,
    (count(*) FILTER (WHERE (bucket = 'natural_increase'::text)))::integer AS natural_increase,
    (count(*) FILTER (WHERE (bucket = 'sales'::text)))::integer AS sales,
    (count(*) FILTER (WHERE (bucket = 'deaths'::text)))::integer AS deaths,
    (count(*) FILTER (WHERE (bucket = 'rations'::text)))::integer AS rations,
    (count(*) FILTER (WHERE (bucket = 'closing'::text)))::integer AS closing
   FROM public.v_stock_year_animal
  GROUP BY fy, fy_label, fy_start, fy_end, species
  ORDER BY species, fy;


--
-- Name: VIEW v_stock_year; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON VIEW public.v_stock_year IS 'Livestock trading account, head only, one row per species per financial year. Opening + in - out should equal closing.';


--
-- Name: v_stock_year_class; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_stock_year_class WITH (security_invoker='on') AS
 SELECT fy,
    fy_label,
    species,
    class,
    (count(*))::integer AS head
   FROM public.v_stock_year_animal
  WHERE (bucket = 'closing'::text)
  GROUP BY fy, fy_label, species, class
  ORDER BY species, fy, class;


--
-- Name: v_subscriber; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_subscriber WITH (security_invoker='on') AS
 SELECT s.id,
    s.farm_id,
    s.email,
    s.first_name,
    s.last_name,
    s.state,
    s.status,
    s.status_on,
    s.status_note,
    s.opted_in_on,
    s.source,
    s.created_at,
    c.id AS customer_id,
    c.name AS customer_name,
    COALESCE(c.orders, 0) AS orders,
    s.interest,
    s.interest_on
   FROM (public.subscriber s
     LEFT JOIN LATERAL ( SELECT vc.id,
            vc.name,
            vc.orders
           FROM public.v_customer vc
          WHERE ((vc.farm_id = s.farm_id) AND (lower(vc.email) = lower(s.email)))
          ORDER BY vc.orders DESC, vc.created_at
         LIMIT 1) c ON (true));


--
-- Name: v_treatment_lpa; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_treatment_lpa AS
SELECT
    NULL::date AS treated_on,
    NULL::text AS description,
    NULL::text AS product_name,
    NULL::text AS batch_number,
    NULL::date AS product_expiry,
    NULL::text AS dose_rate,
    NULL::integer AS withholding_days,
    NULL::integer AS esi_days,
    NULL::date AS safe_for_slaughter,
    NULL::text AS treated_by,
    NULL::text AS treated_by_contact,
    NULL::text AS adverse_reaction,
    NULL::boolean AS broken_needle,
    NULL::bigint AS head_count;


--
-- Name: v_treatment_report; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_treatment_report AS
SELECT
    NULL::uuid AS id,
    NULL::date AS treated_on,
    NULL::text AS description,
    NULL::text AS product_name,
    NULL::text AS batch_number,
    NULL::date AS product_expiry,
    NULL::text AS dose_rate,
    NULL::text AS route,
    NULL::integer AS withholding_days,
    NULL::integer AS esi_days,
    NULL::date AS safe_for_slaughter,
    NULL::text AS treated_by,
    NULL::text AS treated_by_contact,
    NULL::text AS treated_by_shown,
    NULL::text AS contact_shown,
    NULL::text AS adverse_reaction,
    NULL::boolean AS broken_needle,
    NULL::text AS notes,
    NULL::bigint AS head,
    NULL::text AS tags,
    NULL::bigint AS edits,
    NULL::text AS pics,
    NULL::text AS species;


--
-- Name: record_change_log id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.record_change_log ALTER COLUMN id SET DEFAULT nextval('public.record_change_log_id_seq'::regclass);


--
-- Name: ai_semen ai_semen_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_semen
    ADD CONSTRAINT ai_semen_pkey PRIMARY KEY (id);


--
-- Name: animal animal_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.animal
    ADD CONSTRAINT animal_pkey PRIMARY KEY (id);


--
-- Name: animal_status animal_status_animal_id_effective_on_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.animal_status
    ADD CONSTRAINT animal_status_animal_id_effective_on_key UNIQUE (animal_id, effective_on);


--
-- Name: animal_status animal_status_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.animal_status
    ADD CONSTRAINT animal_status_pkey PRIMARY KEY (id);


--
-- Name: asbv asbv_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asbv
    ADD CONSTRAINT asbv_pkey PRIMARY KEY (run_id, animal_id, trait);


--
-- Name: asbv_run asbv_run_farm_id_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asbv_run
    ADD CONSTRAINT asbv_run_farm_id_id_key UNIQUE (farm_id, id);


--
-- Name: asbv_run asbv_run_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asbv_run
    ADD CONSTRAINT asbv_run_pkey PRIMARY KEY (id);


--
-- Name: calving calving_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.calving
    ADD CONSTRAINT calving_pkey PRIMARY KEY (id);


--
-- Name: campaign campaign_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.campaign
    ADD CONSTRAINT campaign_pkey PRIMARY KEY (id);


--
-- Name: consignment_animal consignment_animal_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.consignment_animal
    ADD CONSTRAINT consignment_animal_pkey PRIMARY KEY (consignment_id, animal_id);


--
-- Name: consignment consignment_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.consignment
    ADD CONSTRAINT consignment_pkey PRIMARY KEY (id);


--
-- Name: cryo_txn cryo_txn_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cryo_txn
    ADD CONSTRAINT cryo_txn_pkey PRIMARY KEY (id);


--
-- Name: customer_order customer_order_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.customer_order
    ADD CONSTRAINT customer_order_pkey PRIMARY KEY (id);


--
-- Name: customer customer_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.customer
    ADD CONSTRAINT customer_pkey PRIMARY KEY (id);


--
-- Name: delivery_rate delivery_rate_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.delivery_rate
    ADD CONSTRAINT delivery_rate_pkey PRIMARY KEY (id);


--
-- Name: delivery_zone delivery_zone_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.delivery_zone
    ADD CONSTRAINT delivery_zone_pkey PRIMARY KEY (id);


--
-- Name: embryo embryo_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.embryo
    ADD CONSTRAINT embryo_pkey PRIMARY KEY (id);


--
-- Name: expected_calving expected_calving_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.expected_calving
    ADD CONSTRAINT expected_calving_pkey PRIMARY KEY (id);


--
-- Name: farm_business farm_business_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.farm_business
    ADD CONSTRAINT farm_business_pkey PRIMARY KEY (farm_id);


--
-- Name: farm farm_hostname_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.farm
    ADD CONSTRAINT farm_hostname_key UNIQUE (hostname);


--
-- Name: farm_member farm_member_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.farm_member
    ADD CONSTRAINT farm_member_pkey PRIMARY KEY (farm_id, user_id);


--
-- Name: farm farm_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.farm
    ADD CONSTRAINT farm_pkey PRIMARY KEY (id);


--
-- Name: farm farm_slug_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.farm
    ADD CONSTRAINT farm_slug_key UNIQUE (slug);


--
-- Name: farm_user farm_user_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.farm_user
    ADD CONSTRAINT farm_user_pkey PRIMARY KEY (id);


--
-- Name: feed_adjustment feed_adjustment_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feed_adjustment
    ADD CONSTRAINT feed_adjustment_pkey PRIMARY KEY (id);


--
-- Name: feed_event_animal feed_event_animal_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feed_event_animal
    ADD CONSTRAINT feed_event_animal_pkey PRIMARY KEY (feed_event_id, animal_id);


--
-- Name: feed_event feed_event_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feed_event
    ADD CONSTRAINT feed_event_pkey PRIMARY KEY (id);


--
-- Name: feed_event_ref feed_event_ref_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feed_event_ref
    ADD CONSTRAINT feed_event_ref_pkey PRIMARY KEY (feed_event_id, stock_code);


--
-- Name: feed_source feed_source_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feed_source
    ADD CONSTRAINT feed_source_pkey PRIMARY KEY (id);


--
-- Name: harvest harvest_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.harvest
    ADD CONSTRAINT harvest_pkey PRIMARY KEY (id);


--
-- Name: heartbeat heartbeat_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.heartbeat
    ADD CONSTRAINT heartbeat_pkey PRIMARY KEY (ok);


--
-- Name: heritage heritage_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.heritage
    ADD CONSTRAINT heritage_pkey PRIMARY KEY (id);


--
-- Name: invoice_line invoice_line_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.invoice_line
    ADD CONSTRAINT invoice_line_pkey PRIMARY KEY (id);


--
-- Name: invoice invoice_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.invoice
    ADD CONSTRAINT invoice_pkey PRIMARY KEY (id);


--
-- Name: joining joining_dam_id_season_attempt_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.joining
    ADD CONSTRAINT joining_dam_id_season_attempt_key UNIQUE (dam_id, season, attempt);


--
-- Name: joining joining_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.joining
    ADD CONSTRAINT joining_pkey PRIMARY KEY (id);


--
-- Name: mail mail_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.mail
    ADD CONSTRAINT mail_pkey PRIMARY KEY (id);


--
-- Name: order_line order_line_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.order_line
    ADD CONSTRAINT order_line_pkey PRIMARY KEY (id);


--
-- Name: order_payment order_payment_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.order_payment
    ADD CONSTRAINT order_payment_pkey PRIMARY KEY (id);


--
-- Name: paddock_geometry_log paddock_geometry_log_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paddock_geometry_log
    ADD CONSTRAINT paddock_geometry_log_pkey PRIMARY KEY (id);


--
-- Name: paddock_lineage paddock_lineage_parent_id_child_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paddock_lineage
    ADD CONSTRAINT paddock_lineage_parent_id_child_id_key UNIQUE (parent_id, child_id);


--
-- Name: paddock_lineage paddock_lineage_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paddock_lineage
    ADD CONSTRAINT paddock_lineage_pkey PRIMARY KEY (id);


--
-- Name: paddock paddock_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paddock
    ADD CONSTRAINT paddock_pkey PRIMARY KEY (id);


--
-- Name: paddock_stay paddock_stay_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paddock_stay
    ADD CONSTRAINT paddock_stay_pkey PRIMARY KEY (id);


--
-- Name: past_order past_order_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.past_order
    ADD CONSTRAINT past_order_pkey PRIMARY KEY (id);


--
-- Name: planned_joining planned_joining_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.planned_joining
    ADD CONSTRAINT planned_joining_pkey PRIMARY KEY (id);


--
-- Name: product_option product_option_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.product_option
    ADD CONSTRAINT product_option_pkey PRIMARY KEY (id);


--
-- Name: product product_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.product
    ADD CONSTRAINT product_pkey PRIMARY KEY (id);


--
-- Name: property property_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.property
    ADD CONSTRAINT property_pkey PRIMARY KEY (id);


--
-- Name: record_change_log record_change_log_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.record_change_log
    ADD CONSTRAINT record_change_log_pkey PRIMARY KEY (id);


--
-- Name: shearing_animal shearing_animal_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.shearing_animal
    ADD CONSTRAINT shearing_animal_pkey PRIMARY KEY (shearing_id, animal_id);


--
-- Name: shearing shearing_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.shearing
    ADD CONSTRAINT shearing_pkey PRIMARY KEY (id);


--
-- Name: spray_event spray_event_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.spray_event
    ADD CONSTRAINT spray_event_pkey PRIMARY KEY (id);


--
-- Name: spray_paddock spray_paddock_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.spray_paddock
    ADD CONSTRAINT spray_paddock_pkey PRIMARY KEY (spray_event_id, paddock_id);


--
-- Name: spray_product spray_product_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.spray_product
    ADD CONSTRAINT spray_product_pkey PRIMARY KEY (id);


--
-- Name: subscriber subscriber_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.subscriber
    ADD CONSTRAINT subscriber_pkey PRIMARY KEY (id);


--
-- Name: treatment_animal treatment_animal_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.treatment_animal
    ADD CONSTRAINT treatment_animal_pkey PRIMARY KEY (treatment_id, animal_id);


--
-- Name: treatment treatment_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.treatment
    ADD CONSTRAINT treatment_pkey PRIMARY KEY (id);


--
-- Name: user_pref user_pref_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_pref
    ADD CONSTRAINT user_pref_pkey PRIMARY KEY (user_id);


--
-- Name: weight_event weight_event_animal_id_weighed_on_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.weight_event
    ADD CONSTRAINT weight_event_animal_id_weighed_on_key UNIQUE (animal_id, weighed_on);


--
-- Name: weight_event weight_event_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.weight_event
    ADD CONSTRAINT weight_event_pkey PRIMARY KEY (id);


--
-- Name: ai_semen_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ai_semen_farm_idx ON public.ai_semen USING btree (farm_id);


--
-- Name: ai_semen_mark_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ai_semen_mark_idx ON public.ai_semen USING btree (tank, location, mark_colour);


--
-- Name: ai_semen_sire_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ai_semen_sire_idx ON public.ai_semen USING btree (sire_id);


--
-- Name: ai_semen_where_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ai_semen_where_idx ON public.ai_semen USING btree (tank, location);


--
-- Name: animal_dam_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX animal_dam_idx ON public.animal USING btree (dam_id);


--
-- Name: animal_farm_id_uq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX animal_farm_id_uq ON public.animal USING btree (farm_id, id);


--
-- Name: animal_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX animal_farm_idx ON public.animal USING btree (farm_id);


--
-- Name: animal_nlis_uq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX animal_nlis_uq ON public.animal USING btree (farm_id, nlis_tag) WHERE (nlis_tag IS NOT NULL);


--
-- Name: animal_sg_id_uq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX animal_sg_id_uq ON public.animal USING btree (farm_id, sg_id) WHERE (sg_id IS NOT NULL);


--
-- Name: animal_sire_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX animal_sire_idx ON public.animal USING btree (sire_id);


--
-- Name: animal_species_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX animal_species_idx ON public.animal USING btree (species);


--
-- Name: animal_status_animal_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX animal_status_animal_idx ON public.animal_status USING btree (animal_id, effective_on DESC);


--
-- Name: animal_status_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX animal_status_farm_idx ON public.animal_status USING btree (farm_id);


--
-- Name: animal_stock_code_resident_uq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX animal_stock_code_resident_uq ON public.animal USING btree (farm_id, species, stock_code) WHERE ((origin <> 'reference'::public.origin_t) AND (stock_code IS NOT NULL));


--
-- Name: asbv_animal_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX asbv_animal_idx ON public.asbv USING btree (animal_id, trait);


--
-- Name: asbv_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX asbv_farm_idx ON public.asbv USING btree (farm_id);


--
-- Name: asbv_run_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX asbv_run_farm_idx ON public.asbv_run USING btree (farm_id, analysis_on DESC);


--
-- Name: calving_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX calving_farm_idx ON public.calving USING btree (farm_id);


--
-- Name: campaign_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX campaign_farm_idx ON public.campaign USING btree (farm_id, created_at DESC);


--
-- Name: consignment_animal_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX consignment_animal_farm_idx ON public.consignment_animal USING btree (farm_id);


--
-- Name: consignment_date_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX consignment_date_idx ON public.consignment USING btree (consigned_on DESC);


--
-- Name: consignment_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX consignment_farm_idx ON public.consignment USING btree (farm_id);


--
-- Name: consignment_nvd_uq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX consignment_nvd_uq ON public.consignment USING btree (farm_id, nvd_serial) WHERE (nvd_serial IS NOT NULL);


--
-- Name: cryo_txn_embryo_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX cryo_txn_embryo_idx ON public.cryo_txn USING btree (embryo_id, on_date);


--
-- Name: cryo_txn_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX cryo_txn_farm_idx ON public.cryo_txn USING btree (farm_id);


--
-- Name: cryo_txn_semen_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX cryo_txn_semen_idx ON public.cryo_txn USING btree (ai_semen_id, on_date);


--
-- Name: cryo_txn_unmapped_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX cryo_txn_unmapped_idx ON public.cryo_txn USING btree (female_ref) WHERE ((female_id IS NULL) AND (female_ref IS NOT NULL));


--
-- Name: customer_farm_email_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX customer_farm_email_idx ON public.customer USING btree (farm_id, lower(email));


--
-- Name: customer_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX customer_farm_idx ON public.customer USING btree (farm_id);


--
-- Name: customer_order_customer_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX customer_order_customer_idx ON public.customer_order USING btree (customer_id);


--
-- Name: customer_order_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX customer_order_farm_idx ON public.customer_order USING btree (farm_id);


--
-- Name: customer_order_harvest_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX customer_order_harvest_idx ON public.customer_order USING btree (harvest_id);


--
-- Name: customer_order_no_uq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX customer_order_no_uq ON public.customer_order USING btree (farm_id, order_no);


--
-- Name: delivery_rate_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX delivery_rate_farm_idx ON public.delivery_rate USING btree (farm_id);


--
-- Name: delivery_rate_uq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX delivery_rate_uq ON public.delivery_rate USING btree (farm_id, lower(zone));


--
-- Name: delivery_zone_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX delivery_zone_farm_idx ON public.delivery_zone USING btree (farm_id);


--
-- Name: delivery_zone_postcode_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX delivery_zone_postcode_idx ON public.delivery_zone USING btree (farm_id, postcode);


--
-- Name: delivery_zone_uq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX delivery_zone_uq ON public.delivery_zone USING btree (farm_id, carrier, postcode, lower(suburb));


--
-- Name: embryo_donor_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX embryo_donor_idx ON public.embryo USING btree (donor_id);


--
-- Name: embryo_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX embryo_farm_idx ON public.embryo USING btree (farm_id);


--
-- Name: embryo_where_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX embryo_where_idx ON public.embryo USING btree (tank, location);


--
-- Name: expected_calving_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX expected_calving_farm_idx ON public.expected_calving USING btree (farm_id);


--
-- Name: expected_calving_joining_uq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX expected_calving_joining_uq ON public.expected_calving USING btree (joining_id);


--
-- Name: expected_calving_open_uq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX expected_calving_open_uq ON public.expected_calving USING btree (dam_id, season) WHERE (resolved_calving_id IS NULL);


--
-- Name: feed_adjustment_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX feed_adjustment_farm_idx ON public.feed_adjustment USING btree (farm_id);


--
-- Name: feed_adjustment_source_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX feed_adjustment_source_idx ON public.feed_adjustment USING btree (feed_source_id, adjusted_on DESC);


--
-- Name: feed_event_animal_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX feed_event_animal_farm_idx ON public.feed_event_animal USING btree (farm_id);


--
-- Name: feed_event_date_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX feed_event_date_idx ON public.feed_event USING btree (fed_on DESC);


--
-- Name: feed_event_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX feed_event_farm_idx ON public.feed_event USING btree (farm_id);


--
-- Name: feed_event_paddock_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX feed_event_paddock_idx ON public.feed_event USING btree (paddock_id, fed_on DESC);


--
-- Name: feed_event_ref_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX feed_event_ref_farm_idx ON public.feed_event_ref USING btree (farm_id);


--
-- Name: feed_source_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX feed_source_farm_idx ON public.feed_source USING btree (farm_id);


--
-- Name: feed_source_open_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX feed_source_open_idx ON public.feed_source USING btree (feedstuff) WHERE (exhausted_on IS NULL);


--
-- Name: harvest_farm_code_uq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX harvest_farm_code_uq ON public.harvest USING btree (farm_id, code);


--
-- Name: harvest_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX harvest_farm_idx ON public.harvest USING btree (farm_id);


--
-- Name: heritage_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX heritage_farm_idx ON public.heritage USING btree (farm_id);


--
-- Name: heritage_farm_name_uq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX heritage_farm_name_uq ON public.heritage USING btree (farm_id, name);


--
-- Name: invoice_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX invoice_farm_idx ON public.invoice USING btree (farm_id);


--
-- Name: invoice_line_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX invoice_line_farm_idx ON public.invoice_line USING btree (farm_id);


--
-- Name: invoice_line_invoice_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX invoice_line_invoice_idx ON public.invoice_line USING btree (invoice_id);


--
-- Name: invoice_no_uq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX invoice_no_uq ON public.invoice USING btree (farm_id, invoice_no);


--
-- Name: invoice_order_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX invoice_order_idx ON public.invoice USING btree (order_id);


--
-- Name: joining_dam_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX joining_dam_idx ON public.joining USING btree (dam_id);


--
-- Name: joining_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX joining_farm_idx ON public.joining USING btree (farm_id);


--
-- Name: joining_paddock_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX joining_paddock_idx ON public.joining USING btree (paddock_id);


--
-- Name: joining_semen_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX joining_semen_idx ON public.joining USING btree (ai_semen_id);


--
-- Name: mail_campaign_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX mail_campaign_idx ON public.mail USING btree (campaign_id, status) WHERE (campaign_id IS NOT NULL);


--
-- Name: mail_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX mail_farm_idx ON public.mail USING btree (farm_id, created_at DESC);


--
-- Name: mail_invoice_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX mail_invoice_idx ON public.mail USING btree (invoice_id);


--
-- Name: mail_order_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX mail_order_idx ON public.mail USING btree (order_id);


--
-- Name: mail_payment_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX mail_payment_idx ON public.mail USING btree (payment_id) WHERE (payment_id IS NOT NULL);


--
-- Name: mail_queue_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX mail_queue_idx ON public.mail USING btree (queued_at) WHERE (status = ANY (ARRAY['queued'::text, 'sending'::text]));


--
-- Name: order_line_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX order_line_farm_idx ON public.order_line USING btree (farm_id);


--
-- Name: order_line_order_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX order_line_order_idx ON public.order_line USING btree (order_id);


--
-- Name: order_payment_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX order_payment_farm_idx ON public.order_payment USING btree (farm_id);


--
-- Name: order_payment_order_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX order_payment_order_idx ON public.order_payment USING btree (order_id);


--
-- Name: paddock_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX paddock_farm_idx ON public.paddock USING btree (farm_id);


--
-- Name: paddock_geometry_log_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX paddock_geometry_log_farm_idx ON public.paddock_geometry_log USING btree (farm_id);


--
-- Name: paddock_geometry_log_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX paddock_geometry_log_idx ON public.paddock_geometry_log USING btree (paddock_id, valid_to DESC);


--
-- Name: paddock_lineage_child_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX paddock_lineage_child_idx ON public.paddock_lineage USING btree (child_id);


--
-- Name: paddock_lineage_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX paddock_lineage_farm_idx ON public.paddock_lineage USING btree (farm_id);


--
-- Name: paddock_lineage_parent_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX paddock_lineage_parent_idx ON public.paddock_lineage USING btree (parent_id);


--
-- Name: paddock_name_live_uq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX paddock_name_live_uq ON public.paddock USING btree (property_id, name) WHERE (retired_on IS NULL);


--
-- Name: paddock_stay_animal_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX paddock_stay_animal_idx ON public.paddock_stay USING btree (animal_id, moved_in DESC);


--
-- Name: paddock_stay_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX paddock_stay_farm_idx ON public.paddock_stay USING btree (farm_id);


--
-- Name: paddock_stay_one_current; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX paddock_stay_one_current ON public.paddock_stay USING btree (animal_id) WHERE (moved_out IS NULL);


--
-- Name: paddock_stay_paddock_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX paddock_stay_paddock_idx ON public.paddock_stay USING btree (paddock_id) WHERE (moved_out IS NULL);


--
-- Name: past_order_customer_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX past_order_customer_idx ON public.past_order USING btree (customer_id);


--
-- Name: past_order_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX past_order_farm_idx ON public.past_order USING btree (farm_id);


--
-- Name: past_order_ref_uq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX past_order_ref_uq ON public.past_order USING btree (farm_id, source, ref);


--
-- Name: planned_joining_dam_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX planned_joining_dam_idx ON public.planned_joining USING btree (dam_id);


--
-- Name: planned_joining_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX planned_joining_farm_idx ON public.planned_joining USING btree (farm_id);


--
-- Name: planned_joining_open_attempt_uq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX planned_joining_open_attempt_uq ON public.planned_joining USING btree (dam_id, season, attempt) WHERE ((joining_id IS NULL) AND (cancelled_on IS NULL));


--
-- Name: planned_joining_open_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX planned_joining_open_idx ON public.planned_joining USING btree (dam_id, season) WHERE ((joining_id IS NULL) AND (cancelled_on IS NULL));


--
-- Name: product_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX product_farm_idx ON public.product USING btree (farm_id);


--
-- Name: product_farm_slug_uq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX product_farm_slug_uq ON public.product USING btree (farm_id, slug);


--
-- Name: product_option_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX product_option_farm_idx ON public.product_option USING btree (farm_id);


--
-- Name: product_option_product_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX product_option_product_idx ON public.product_option USING btree (product_id);


--
-- Name: property_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX property_farm_idx ON public.property USING btree (farm_id);


--
-- Name: property_farm_pic_uq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX property_farm_pic_uq ON public.property USING btree (farm_id, pic);


--
-- Name: property_one_primary; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX property_one_primary ON public.property USING btree (farm_id) WHERE is_primary;


--
-- Name: record_change_log_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX record_change_log_farm_idx ON public.record_change_log USING btree (farm_id);


--
-- Name: record_change_log_row_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX record_change_log_row_idx ON public.record_change_log USING btree (table_name, row_id, changed_at DESC);


--
-- Name: record_change_log_when_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX record_change_log_when_idx ON public.record_change_log USING btree (changed_at DESC);


--
-- Name: shearing_animal_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX shearing_animal_farm_idx ON public.shearing_animal USING btree (farm_id);


--
-- Name: shearing_date_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX shearing_date_idx ON public.shearing USING btree (shorn_on DESC);


--
-- Name: shearing_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX shearing_farm_idx ON public.shearing USING btree (farm_id);


--
-- Name: spray_event_date_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX spray_event_date_idx ON public.spray_event USING btree (applied_on DESC);


--
-- Name: spray_event_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX spray_event_farm_idx ON public.spray_event USING btree (farm_id);


--
-- Name: spray_paddock_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX spray_paddock_farm_idx ON public.spray_paddock USING btree (farm_id);


--
-- Name: spray_paddock_paddock_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX spray_paddock_paddock_idx ON public.spray_paddock USING btree (paddock_id);


--
-- Name: spray_product_event_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX spray_product_event_idx ON public.spray_product USING btree (spray_event_id);


--
-- Name: spray_product_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX spray_product_farm_idx ON public.spray_product USING btree (farm_id);


--
-- Name: subscriber_email_uq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX subscriber_email_uq ON public.subscriber USING btree (farm_id, lower(email));


--
-- Name: subscriber_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX subscriber_farm_idx ON public.subscriber USING btree (farm_id);


--
-- Name: subscriber_interest_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX subscriber_interest_idx ON public.subscriber USING btree (farm_id, interest_on) WHERE (interest_on IS NOT NULL);


--
-- Name: subscriber_token_uq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX subscriber_token_uq ON public.subscriber USING btree (token);


--
-- Name: treatment_animal_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX treatment_animal_farm_idx ON public.treatment_animal USING btree (farm_id);


--
-- Name: treatment_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX treatment_farm_idx ON public.treatment USING btree (farm_id);


--
-- Name: weight_event_farm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX weight_event_farm_idx ON public.weight_event USING btree (farm_id);


--
-- Name: v_consignment _RETURN; Type: RULE; Schema: public; Owner: -
--

CREATE OR REPLACE VIEW public.v_consignment WITH (security_invoker='on') AS
 SELECT c.id,
    c.direction,
    c.consigned_on,
    c.nvd_kind,
    c.nvd_serial,
    c.waybill_no,
    c.nlis_upload_id,
    c.nlis_sent_on,
    c.destination_kind,
    c.destination,
    c.destination_pic,
    c.counterparty,
    c.carrier,
    c.vehicle_rego,
    c.head_declared,
    c.notes,
    c.q_owned_since_birth,
    c.q_ram_fed,
    c.q_byproduct_fed,
    c.q_within_whp,
    c.q_hgp_treated,
    c.q_chemical_risk,
    c.q_movement_restriction,
    c.declared_by,
    c.declared_on,
    c.recorded_by,
    c.created_at,
    u.display_name AS recorded_by_name,
    count(ca.animal_id) AS head,
    string_agg(a.stock_code, ', '::text ORDER BY a.stock_code) AS tags,
    sum(ca.sale_weight_kg) AS total_kg,
    sum(ca.amount_ex_gst) AS total_ex_gst,
    ( SELECT count(*) AS count
           FROM public.record_change_log l
          WHERE ((l.table_name = 'consignment'::text) AND (l.row_id = c.id))) AS edits,
    string_agg(DISTINCT (a.species)::text, ', '::text) AS species
   FROM (((public.consignment c
     LEFT JOIN public.farm_user u ON ((u.id = c.recorded_by)))
     LEFT JOIN public.consignment_animal ca ON ((ca.consignment_id = c.id)))
     LEFT JOIN public.animal a ON ((a.id = ca.animal_id)))
  GROUP BY c.id, u.display_name;


--
-- Name: v_paddock_current _RETURN; Type: RULE; Schema: public; Owner: -
--

CREATE OR REPLACE VIEW public.v_paddock_current WITH (security_invoker='on') AS
 SELECT p.id,
    p.name,
    p.code,
    p.colour,
    p.geometry,
    p.area_ha,
    p.notes,
    p.sort_order,
    p.retired_on,
    count(s.animal_id) AS head,
        CASE
            WHEN (p.area_ha > (0)::numeric) THEN round(((count(s.animal_id))::numeric / p.area_ha), 2)
            ELSE NULL::numeric
        END AS head_per_ha,
    min(s.moved_in) AS grazing_since,
    ((EXISTS ( SELECT 1
           FROM public.paddock_stay h
          WHERE (h.paddock_id = p.id))) OR (EXISTS ( SELECT 1
           FROM public.paddock_lineage l
          WHERE ((l.parent_id = p.id) OR (l.child_id = p.id))))) AS has_history
   FROM (public.paddock p
     LEFT JOIN public.paddock_stay s ON (((s.paddock_id = p.id) AND (s.moved_out IS NULL))))
  WHERE (p.retired_on IS NULL)
  GROUP BY p.id;


--
-- Name: v_shearing _RETURN; Type: RULE; Schema: public; Owner: -
--

CREATE OR REPLACE VIEW public.v_shearing WITH (security_invoker='on') AS
 SELECT s.id,
    s.shorn_on,
    s.kind,
    s.description,
    s.contractor,
    s.bales,
    s.micron,
    s.notes,
    count(sa.animal_id) AS head,
    string_agg(a.stock_code, ', '::text ORDER BY a.stock_code) AS tags,
    ( SELECT count(*) AS count
           FROM public.record_change_log l
          WHERE ((l.table_name = 'shearing'::text) AND (l.row_id = s.id))) AS edits
   FROM ((public.shearing s
     LEFT JOIN public.shearing_animal sa ON ((sa.shearing_id = s.id)))
     LEFT JOIN public.animal a ON ((a.id = sa.animal_id)))
  GROUP BY s.id;


--
-- Name: v_treatment_lpa _RETURN; Type: RULE; Schema: public; Owner: -
--

CREATE OR REPLACE VIEW public.v_treatment_lpa WITH (security_invoker='on') AS
 SELECT t.treated_on,
    t.description,
    t.product_name,
    t.batch_number,
    t.product_expiry,
    t.dose_rate,
    t.withholding_days,
    t.esi_days,
    t.safe_for_slaughter,
    COALESCE(t.treated_by, u.display_name) AS treated_by,
    COALESCE(t.treated_by_contact, u.phone) AS treated_by_contact,
    t.adverse_reaction,
    t.broken_needle,
    count(ta.animal_id) AS head_count
   FROM ((public.treatment t
     LEFT JOIN public.farm_user u ON ((u.id = t.recorded_by)))
     LEFT JOIN public.treatment_animal ta ON ((ta.treatment_id = t.id)))
  GROUP BY t.id, u.display_name, u.phone;


--
-- Name: v_treatment_report _RETURN; Type: RULE; Schema: public; Owner: -
--

CREATE OR REPLACE VIEW public.v_treatment_report WITH (security_invoker='on') AS
 SELECT t.id,
    t.treated_on,
    t.description,
    t.product_name,
    t.batch_number,
    t.product_expiry,
    t.dose_rate,
    t.route,
    t.withholding_days,
    t.esi_days,
    t.safe_for_slaughter,
    t.treated_by,
    t.treated_by_contact,
    COALESCE(t.treated_by, u.display_name) AS treated_by_shown,
    COALESCE(t.treated_by_contact, u.phone) AS contact_shown,
    t.adverse_reaction,
    t.broken_needle,
    t.notes,
    count(ta.animal_id) AS head,
    string_agg(a.stock_code, ', '::text ORDER BY a.stock_code) AS tags,
    ( SELECT count(*) AS count
           FROM public.record_change_log l
          WHERE ((l.table_name = 'treatment'::text) AND (l.row_id = t.id))) AS edits,
    string_agg(DISTINCT pr.pic, ', '::text) AS pics,
    string_agg(DISTINCT (a.species)::text, ', '::text) AS species
   FROM ((((public.treatment t
     LEFT JOIN public.farm_user u ON ((u.id = t.recorded_by)))
     LEFT JOIN public.treatment_animal ta ON ((ta.treatment_id = t.id)))
     LEFT JOIN public.animal a ON ((a.id = ta.animal_id)))
     LEFT JOIN public.property pr ON ((pr.id = a.property_id)))
  GROUP BY t.id, u.display_name, u.phone;


--
-- Name: ai_semen ai_semen_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER ai_semen_changed AFTER DELETE OR UPDATE ON public.ai_semen FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: ai_semen ai_semen_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER ai_semen_farm BEFORE INSERT OR UPDATE ON public.ai_semen FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('animal', 'sire_id');


--
-- Name: animal animal_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER animal_changed AFTER DELETE OR UPDATE ON public.animal FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: animal animal_code_parts; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER animal_code_parts BEFORE INSERT OR UPDATE OF stock_code ON public.animal FOR EACH ROW EXECUTE FUNCTION public.animal_code_parts();


--
-- Name: animal animal_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER animal_farm BEFORE INSERT OR UPDATE ON public.animal FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('animal', 'dam_id', 'animal', 'sire_id', 'property', 'property_id', 'property', 'origin_property_id', 'heritage', 'heritage_id');


--
-- Name: animal animal_gestation_moves_plans; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER animal_gestation_moves_plans AFTER UPDATE OF gestation_days ON public.animal FOR EACH ROW EXECUTE FUNCTION public.dam_gestation_moves_plans();


--
-- Name: animal_status animal_status_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER animal_status_farm BEFORE INSERT OR UPDATE ON public.animal_status FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('animal', 'animal_id');


--
-- Name: calving calving_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER calving_changed AFTER DELETE OR UPDATE ON public.calving FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: calving calving_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER calving_farm BEFORE INSERT OR UPDATE ON public.calving FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('animal', 'dam_id', 'joining', 'joining_id', 'animal', 'calf_id');


--
-- Name: calving calving_resolves; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER calving_resolves AFTER INSERT ON public.calving FOR EACH ROW EXECUTE FUNCTION public.resolve_expected_calving();


--
-- Name: campaign campaign_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER campaign_changed AFTER DELETE OR UPDATE ON public.campaign FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: consignment_animal consignment_animal_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER consignment_animal_farm BEFORE INSERT OR UPDATE ON public.consignment_animal FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('consignment', 'consignment_id', 'animal', 'animal_id');


--
-- Name: consignment consignment_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER consignment_changed AFTER DELETE OR UPDATE ON public.consignment FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: cryo_txn cryo_txn_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER cryo_txn_changed AFTER DELETE OR UPDATE ON public.cryo_txn FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: cryo_txn cryo_txn_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER cryo_txn_farm BEFORE INSERT OR UPDATE ON public.cryo_txn FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('ai_semen', 'ai_semen_id', 'embryo', 'embryo_id', 'animal', 'female_id', 'joining', 'joining_id');


--
-- Name: customer customer_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER customer_changed AFTER DELETE OR UPDATE ON public.customer FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: customer_order customer_order_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER customer_order_changed AFTER DELETE OR UPDATE ON public.customer_order FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: customer_order customer_order_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER customer_order_farm BEFORE INSERT OR UPDATE ON public.customer_order FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('customer', 'customer_id', 'harvest', 'harvest_id');


--
-- Name: customer_order customer_order_no; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER customer_order_no BEFORE INSERT ON public.customer_order FOR EACH ROW EXECUTE FUNCTION public.next_order_no();


--
-- Name: delivery_rate delivery_rate_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER delivery_rate_changed AFTER DELETE OR UPDATE ON public.delivery_rate FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: embryo embryo_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER embryo_changed AFTER DELETE OR UPDATE ON public.embryo FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: embryo embryo_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER embryo_farm BEFORE INSERT OR UPDATE ON public.embryo FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('animal', 'donor_id', 'animal', 'sire_id');


--
-- Name: expected_calving expected_calving_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER expected_calving_farm BEFORE INSERT OR UPDATE ON public.expected_calving FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('animal', 'dam_id', 'joining', 'joining_id', 'animal', 'sire_id');


--
-- Name: feed_adjustment feed_adjustment_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER feed_adjustment_changed AFTER DELETE OR UPDATE ON public.feed_adjustment FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: feed_adjustment feed_adjustment_empties_source; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER feed_adjustment_empties_source AFTER INSERT OR DELETE OR UPDATE ON public.feed_adjustment FOR EACH ROW EXECUTE FUNCTION public.feed_line_changed();


--
-- Name: feed_adjustment feed_adjustment_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER feed_adjustment_farm BEFORE INSERT OR UPDATE ON public.feed_adjustment FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('feed_source', 'feed_source_id');


--
-- Name: feed_event_animal feed_event_animal_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER feed_event_animal_farm BEFORE INSERT OR UPDATE ON public.feed_event_animal FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('feed_event', 'feed_event_id', 'animal', 'animal_id');


--
-- Name: feed_event feed_event_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER feed_event_changed AFTER DELETE OR UPDATE ON public.feed_event FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: feed_event feed_event_empties_source; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER feed_event_empties_source AFTER INSERT OR DELETE OR UPDATE ON public.feed_event FOR EACH ROW EXECUTE FUNCTION public.feed_line_changed();


--
-- Name: feed_event feed_event_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER feed_event_farm BEFORE INSERT OR UPDATE ON public.feed_event FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('feed_source', 'feed_source_id', 'paddock', 'paddock_id');


--
-- Name: feed_event_ref feed_event_ref_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER feed_event_ref_farm BEFORE INSERT OR UPDATE ON public.feed_event_ref FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('feed_event', 'feed_event_id');


--
-- Name: feed_source feed_source_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER feed_source_changed AFTER DELETE OR UPDATE ON public.feed_source FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: feed_source feed_source_exhausted; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER feed_source_exhausted AFTER UPDATE ON public.feed_source FOR EACH ROW EXECUTE FUNCTION public.close_feed_runs_on_exhaustion();


--
-- Name: feed_source feed_source_quantity_set; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER feed_source_quantity_set AFTER UPDATE OF quantity ON public.feed_source FOR EACH ROW EXECUTE FUNCTION public.feed_source_quantity_changed();


--
-- Name: harvest harvest_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER harvest_changed AFTER DELETE OR UPDATE ON public.harvest FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: invoice invoice_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER invoice_changed AFTER DELETE OR UPDATE ON public.invoice FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: invoice invoice_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER invoice_farm BEFORE INSERT OR UPDATE ON public.invoice FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('customer_order', 'order_id', 'customer', 'customer_id');


--
-- Name: invoice_line invoice_line_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER invoice_line_changed AFTER DELETE OR UPDATE ON public.invoice_line FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: invoice_line invoice_line_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER invoice_line_farm BEFORE INSERT OR UPDATE ON public.invoice_line FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('invoice', 'invoice_id');


--
-- Name: invoice invoice_no; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER invoice_no BEFORE INSERT ON public.invoice FOR EACH ROW EXECUTE FUNCTION public.next_invoice_no();


--
-- Name: joining joining_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER joining_changed AFTER DELETE OR UPDATE ON public.joining FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: joining joining_expects; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER joining_expects AFTER INSERT OR UPDATE OF due_on, outcome, dam_id, sire_id, season, cycle, attempt, joined_on ON public.joining FOR EACH ROW EXECUTE FUNCTION public.sync_expected_calving();


--
-- Name: joining joining_expects_del; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER joining_expects_del AFTER DELETE ON public.joining FOR EACH ROW EXECUTE FUNCTION public.sync_expected_calving_del();


--
-- Name: joining joining_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER joining_farm BEFORE INSERT OR UPDATE ON public.joining FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('animal', 'dam_id', 'animal', 'sire_id', 'ai_semen', 'ai_semen_id', 'paddock', 'paddock_id');


--
-- Name: joining joining_fulfils_plan; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER joining_fulfils_plan AFTER INSERT ON public.joining FOR EACH ROW EXECUTE FUNCTION public.plan_fulfilled();


--
-- Name: joining joining_held_drops_backups; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER joining_held_drops_backups AFTER UPDATE OF outcome ON public.joining FOR EACH ROW EXECUTE FUNCTION public.plan_backups_not_needed();


--
-- Name: joining joining_season; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER joining_season BEFORE INSERT OR UPDATE OF due_on, season ON public.joining FOR EACH ROW EXECUTE FUNCTION public.joining_season();


--
-- Name: order_line order_line_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER order_line_changed AFTER DELETE OR UPDATE ON public.order_line FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: order_line order_line_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER order_line_farm BEFORE INSERT OR UPDATE ON public.order_line FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('customer_order', 'order_id', 'product_option', 'product_option_id');


--
-- Name: order_payment order_payment_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER order_payment_changed AFTER DELETE OR UPDATE ON public.order_payment FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: order_payment order_payment_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER order_payment_farm BEFORE INSERT OR UPDATE ON public.order_payment FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('customer_order', 'order_id');


--
-- Name: paddock paddock_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER paddock_farm BEFORE INSERT OR UPDATE ON public.paddock FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('property', 'property_id');


--
-- Name: paddock paddock_geometry_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER paddock_geometry_changed BEFORE UPDATE ON public.paddock FOR EACH ROW EXECUTE FUNCTION public.log_paddock_geometry();


--
-- Name: paddock_geometry_log paddock_geometry_log_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER paddock_geometry_log_farm BEFORE INSERT OR UPDATE ON public.paddock_geometry_log FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('paddock', 'paddock_id');


--
-- Name: paddock_lineage paddock_lineage_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER paddock_lineage_farm BEFORE INSERT OR UPDATE ON public.paddock_lineage FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('paddock', 'parent_id', 'paddock', 'child_id');


--
-- Name: paddock_stay paddock_stay_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER paddock_stay_farm BEFORE INSERT OR UPDATE ON public.paddock_stay FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('paddock', 'paddock_id', 'animal', 'animal_id');


--
-- Name: planned_joining planned_joining_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER planned_joining_changed AFTER DELETE OR UPDATE ON public.planned_joining FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: planned_joining planned_joining_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER planned_joining_farm BEFORE INSERT OR UPDATE ON public.planned_joining FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('animal', 'dam_id', 'animal', 'sire_id', 'ai_semen', 'ai_semen_id', 'paddock', 'paddock_id', 'joining', 'joining_id');


--
-- Name: planned_joining planned_joining_season; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER planned_joining_season BEFORE INSERT OR UPDATE OF planned_on, gestation_days, dam_id, season ON public.planned_joining FOR EACH ROW EXECUTE FUNCTION public.planned_joining_season();


--
-- Name: product_option product_option_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER product_option_farm BEFORE INSERT OR UPDATE ON public.product_option FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('product', 'product_id');


--
-- Name: shearing_animal shearing_animal_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER shearing_animal_farm BEFORE INSERT OR UPDATE ON public.shearing_animal FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('shearing', 'shearing_id', 'animal', 'animal_id');


--
-- Name: shearing shearing_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER shearing_changed AFTER DELETE OR UPDATE ON public.shearing FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: spray_event spray_event_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER spray_event_changed AFTER DELETE OR UPDATE ON public.spray_event FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: spray_paddock spray_paddock_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER spray_paddock_farm BEFORE INSERT OR UPDATE ON public.spray_paddock FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('spray_event', 'spray_event_id', 'paddock', 'paddock_id');


--
-- Name: spray_product spray_product_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER spray_product_changed AFTER DELETE OR UPDATE ON public.spray_product FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: spray_product spray_product_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER spray_product_farm BEFORE INSERT OR UPDATE ON public.spray_product FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('spray_event', 'spray_event_id');


--
-- Name: subscriber subscriber_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER subscriber_changed AFTER DELETE OR UPDATE ON public.subscriber FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: treatment_animal treatment_animal_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER treatment_animal_farm BEFORE INSERT OR UPDATE ON public.treatment_animal FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('treatment', 'treatment_id', 'animal', 'animal_id');


--
-- Name: treatment treatment_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER treatment_changed AFTER DELETE OR UPDATE ON public.treatment FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: weight_event weight_event_changed; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER weight_event_changed AFTER DELETE OR UPDATE ON public.weight_event FOR EACH ROW EXECUTE FUNCTION public.log_record_change();


--
-- Name: weight_event weight_event_farm; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER weight_event_farm BEFORE INSERT OR UPDATE ON public.weight_event FOR EACH ROW EXECUTE FUNCTION public.farm_id_from_parent('animal', 'animal_id');


--
-- Name: ai_semen ai_semen_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_semen
    ADD CONSTRAINT ai_semen_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.farm_user(id);


--
-- Name: ai_semen ai_semen_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_semen
    ADD CONSTRAINT ai_semen_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: ai_semen ai_semen_sire_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_semen
    ADD CONSTRAINT ai_semen_sire_id_fkey FOREIGN KEY (sire_id) REFERENCES public.animal(id);


--
-- Name: animal animal_dam_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.animal
    ADD CONSTRAINT animal_dam_id_fkey FOREIGN KEY (dam_id) REFERENCES public.animal(id);


--
-- Name: animal animal_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.animal
    ADD CONSTRAINT animal_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: animal animal_heritage_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.animal
    ADD CONSTRAINT animal_heritage_id_fkey FOREIGN KEY (heritage_id) REFERENCES public.heritage(id);


--
-- Name: animal animal_origin_property_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.animal
    ADD CONSTRAINT animal_origin_property_id_fkey FOREIGN KEY (origin_property_id) REFERENCES public.property(id);


--
-- Name: animal animal_property_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.animal
    ADD CONSTRAINT animal_property_id_fkey FOREIGN KEY (property_id) REFERENCES public.property(id);


--
-- Name: animal animal_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.animal
    ADD CONSTRAINT animal_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.farm_user(id);


--
-- Name: animal animal_sire_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.animal
    ADD CONSTRAINT animal_sire_id_fkey FOREIGN KEY (sire_id) REFERENCES public.animal(id);


--
-- Name: animal_status animal_status_animal_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.animal_status
    ADD CONSTRAINT animal_status_animal_id_fkey FOREIGN KEY (animal_id) REFERENCES public.animal(id) ON DELETE CASCADE;


--
-- Name: animal_status animal_status_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.animal_status
    ADD CONSTRAINT animal_status_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: animal_status animal_status_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.animal_status
    ADD CONSTRAINT animal_status_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.farm_user(id);


--
-- Name: asbv asbv_farm_id_animal_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asbv
    ADD CONSTRAINT asbv_farm_id_animal_id_fkey FOREIGN KEY (farm_id, animal_id) REFERENCES public.animal(farm_id, id) ON DELETE CASCADE;


--
-- Name: asbv asbv_farm_id_run_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asbv
    ADD CONSTRAINT asbv_farm_id_run_id_fkey FOREIGN KEY (farm_id, run_id) REFERENCES public.asbv_run(farm_id, id) ON DELETE CASCADE;


--
-- Name: asbv_run asbv_run_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asbv_run
    ADD CONSTRAINT asbv_run_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id) ON DELETE CASCADE;


--
-- Name: asbv_run asbv_run_imported_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asbv_run
    ADD CONSTRAINT asbv_run_imported_by_fkey FOREIGN KEY (imported_by) REFERENCES public.farm_user(id);


--
-- Name: calving calving_calf_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.calving
    ADD CONSTRAINT calving_calf_id_fkey FOREIGN KEY (calf_id) REFERENCES public.animal(id);


--
-- Name: calving calving_dam_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.calving
    ADD CONSTRAINT calving_dam_id_fkey FOREIGN KEY (dam_id) REFERENCES public.animal(id) ON DELETE CASCADE;


--
-- Name: calving calving_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.calving
    ADD CONSTRAINT calving_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: calving calving_joining_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.calving
    ADD CONSTRAINT calving_joining_id_fkey FOREIGN KEY (joining_id) REFERENCES public.joining(id) ON DELETE SET NULL;


--
-- Name: calving calving_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.calving
    ADD CONSTRAINT calving_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.farm_user(id);


--
-- Name: campaign campaign_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.campaign
    ADD CONSTRAINT campaign_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: campaign campaign_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.campaign
    ADD CONSTRAINT campaign_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.farm_user(id);


--
-- Name: campaign campaign_sent_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.campaign
    ADD CONSTRAINT campaign_sent_by_fkey FOREIGN KEY (sent_by) REFERENCES public.farm_user(id);


--
-- Name: consignment_animal consignment_animal_animal_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.consignment_animal
    ADD CONSTRAINT consignment_animal_animal_id_fkey FOREIGN KEY (animal_id) REFERENCES public.animal(id) ON DELETE RESTRICT;


--
-- Name: consignment_animal consignment_animal_consignment_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.consignment_animal
    ADD CONSTRAINT consignment_animal_consignment_id_fkey FOREIGN KEY (consignment_id) REFERENCES public.consignment(id) ON DELETE CASCADE;


--
-- Name: consignment_animal consignment_animal_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.consignment_animal
    ADD CONSTRAINT consignment_animal_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: consignment consignment_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.consignment
    ADD CONSTRAINT consignment_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: consignment consignment_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.consignment
    ADD CONSTRAINT consignment_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.farm_user(id);


--
-- Name: cryo_txn cryo_txn_ai_semen_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cryo_txn
    ADD CONSTRAINT cryo_txn_ai_semen_id_fkey FOREIGN KEY (ai_semen_id) REFERENCES public.ai_semen(id) ON DELETE CASCADE;


--
-- Name: cryo_txn cryo_txn_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cryo_txn
    ADD CONSTRAINT cryo_txn_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.farm_user(id);


--
-- Name: cryo_txn cryo_txn_embryo_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cryo_txn
    ADD CONSTRAINT cryo_txn_embryo_id_fkey FOREIGN KEY (embryo_id) REFERENCES public.embryo(id) ON DELETE CASCADE;


--
-- Name: cryo_txn cryo_txn_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cryo_txn
    ADD CONSTRAINT cryo_txn_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: cryo_txn cryo_txn_female_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cryo_txn
    ADD CONSTRAINT cryo_txn_female_id_fkey FOREIGN KEY (female_id) REFERENCES public.animal(id);


--
-- Name: cryo_txn cryo_txn_joining_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cryo_txn
    ADD CONSTRAINT cryo_txn_joining_id_fkey FOREIGN KEY (joining_id) REFERENCES public.joining(id) ON DELETE SET NULL;


--
-- Name: customer customer_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.customer
    ADD CONSTRAINT customer_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: customer_order customer_order_customer_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.customer_order
    ADD CONSTRAINT customer_order_customer_id_fkey FOREIGN KEY (customer_id) REFERENCES public.customer(id);


--
-- Name: customer_order customer_order_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.customer_order
    ADD CONSTRAINT customer_order_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: customer_order customer_order_harvest_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.customer_order
    ADD CONSTRAINT customer_order_harvest_id_fkey FOREIGN KEY (harvest_id) REFERENCES public.harvest(id);


--
-- Name: customer_order customer_order_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.customer_order
    ADD CONSTRAINT customer_order_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.farm_user(id);


--
-- Name: customer customer_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.customer
    ADD CONSTRAINT customer_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.farm_user(id);


--
-- Name: delivery_rate delivery_rate_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.delivery_rate
    ADD CONSTRAINT delivery_rate_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: delivery_zone delivery_zone_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.delivery_zone
    ADD CONSTRAINT delivery_zone_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: embryo embryo_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.embryo
    ADD CONSTRAINT embryo_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.farm_user(id);


--
-- Name: embryo embryo_donor_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.embryo
    ADD CONSTRAINT embryo_donor_id_fkey FOREIGN KEY (donor_id) REFERENCES public.animal(id);


--
-- Name: embryo embryo_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.embryo
    ADD CONSTRAINT embryo_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: embryo embryo_sire_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.embryo
    ADD CONSTRAINT embryo_sire_id_fkey FOREIGN KEY (sire_id) REFERENCES public.animal(id);


--
-- Name: expected_calving expected_calving_dam_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.expected_calving
    ADD CONSTRAINT expected_calving_dam_id_fkey FOREIGN KEY (dam_id) REFERENCES public.animal(id) ON DELETE CASCADE;


--
-- Name: expected_calving expected_calving_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.expected_calving
    ADD CONSTRAINT expected_calving_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: expected_calving expected_calving_joining_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.expected_calving
    ADD CONSTRAINT expected_calving_joining_id_fkey FOREIGN KEY (joining_id) REFERENCES public.joining(id) ON DELETE CASCADE;


--
-- Name: expected_calving expected_calving_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.expected_calving
    ADD CONSTRAINT expected_calving_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.farm_user(id);


--
-- Name: expected_calving expected_calving_resolved_calving_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.expected_calving
    ADD CONSTRAINT expected_calving_resolved_calving_id_fkey FOREIGN KEY (resolved_calving_id) REFERENCES public.calving(id);


--
-- Name: expected_calving expected_calving_sire_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.expected_calving
    ADD CONSTRAINT expected_calving_sire_id_fkey FOREIGN KEY (sire_id) REFERENCES public.animal(id);


--
-- Name: farm_business farm_business_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.farm_business
    ADD CONSTRAINT farm_business_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id) ON DELETE CASCADE;


--
-- Name: farm_member farm_member_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.farm_member
    ADD CONSTRAINT farm_member_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id) ON DELETE CASCADE;


--
-- Name: farm_member farm_member_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.farm_member
    ADD CONSTRAINT farm_member_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.farm_user(id) ON DELETE CASCADE;


--
-- Name: farm_user farm_user_current_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.farm_user
    ADD CONSTRAINT farm_user_current_farm_id_fkey FOREIGN KEY (current_farm_id) REFERENCES public.farm(id);


--
-- Name: farm_user farm_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.farm_user
    ADD CONSTRAINT farm_user_id_fkey FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: feed_adjustment feed_adjustment_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feed_adjustment
    ADD CONSTRAINT feed_adjustment_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: feed_adjustment feed_adjustment_feed_source_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feed_adjustment
    ADD CONSTRAINT feed_adjustment_feed_source_id_fkey FOREIGN KEY (feed_source_id) REFERENCES public.feed_source(id) ON DELETE CASCADE;


--
-- Name: feed_adjustment feed_adjustment_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feed_adjustment
    ADD CONSTRAINT feed_adjustment_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.farm_user(id);


--
-- Name: feed_event_animal feed_event_animal_animal_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feed_event_animal
    ADD CONSTRAINT feed_event_animal_animal_id_fkey FOREIGN KEY (animal_id) REFERENCES public.animal(id) ON DELETE CASCADE;


--
-- Name: feed_event_animal feed_event_animal_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feed_event_animal
    ADD CONSTRAINT feed_event_animal_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: feed_event_animal feed_event_animal_feed_event_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feed_event_animal
    ADD CONSTRAINT feed_event_animal_feed_event_id_fkey FOREIGN KEY (feed_event_id) REFERENCES public.feed_event(id) ON DELETE CASCADE;


--
-- Name: feed_event feed_event_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feed_event
    ADD CONSTRAINT feed_event_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: feed_event feed_event_feed_source_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feed_event
    ADD CONSTRAINT feed_event_feed_source_id_fkey FOREIGN KEY (feed_source_id) REFERENCES public.feed_source(id) ON DELETE RESTRICT;


--
-- Name: feed_event feed_event_paddock_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feed_event
    ADD CONSTRAINT feed_event_paddock_id_fkey FOREIGN KEY (paddock_id) REFERENCES public.paddock(id) ON DELETE RESTRICT;


--
-- Name: feed_event feed_event_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feed_event
    ADD CONSTRAINT feed_event_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.farm_user(id);


--
-- Name: feed_event_ref feed_event_ref_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feed_event_ref
    ADD CONSTRAINT feed_event_ref_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: feed_event_ref feed_event_ref_feed_event_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feed_event_ref
    ADD CONSTRAINT feed_event_ref_feed_event_id_fkey FOREIGN KEY (feed_event_id) REFERENCES public.feed_event(id) ON DELETE CASCADE;


--
-- Name: feed_source feed_source_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feed_source
    ADD CONSTRAINT feed_source_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: feed_source feed_source_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.feed_source
    ADD CONSTRAINT feed_source_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.farm_user(id);


--
-- Name: harvest harvest_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.harvest
    ADD CONSTRAINT harvest_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: harvest harvest_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.harvest
    ADD CONSTRAINT harvest_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.farm_user(id);


--
-- Name: heritage heritage_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.heritage
    ADD CONSTRAINT heritage_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: invoice invoice_customer_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.invoice
    ADD CONSTRAINT invoice_customer_id_fkey FOREIGN KEY (customer_id) REFERENCES public.customer(id);


--
-- Name: invoice invoice_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.invoice
    ADD CONSTRAINT invoice_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: invoice_line invoice_line_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.invoice_line
    ADD CONSTRAINT invoice_line_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: invoice_line invoice_line_invoice_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.invoice_line
    ADD CONSTRAINT invoice_line_invoice_id_fkey FOREIGN KEY (invoice_id) REFERENCES public.invoice(id) ON DELETE CASCADE;


--
-- Name: invoice invoice_order_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.invoice
    ADD CONSTRAINT invoice_order_id_fkey FOREIGN KEY (order_id) REFERENCES public.customer_order(id);


--
-- Name: invoice invoice_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.invoice
    ADD CONSTRAINT invoice_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.farm_user(id);


--
-- Name: joining joining_ai_semen_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.joining
    ADD CONSTRAINT joining_ai_semen_id_fkey FOREIGN KEY (ai_semen_id) REFERENCES public.ai_semen(id);


--
-- Name: joining joining_dam_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.joining
    ADD CONSTRAINT joining_dam_id_fkey FOREIGN KEY (dam_id) REFERENCES public.animal(id) ON DELETE CASCADE;


--
-- Name: joining joining_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.joining
    ADD CONSTRAINT joining_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: joining joining_paddock_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.joining
    ADD CONSTRAINT joining_paddock_id_fkey FOREIGN KEY (paddock_id) REFERENCES public.paddock(id);


--
-- Name: joining joining_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.joining
    ADD CONSTRAINT joining_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.farm_user(id);


--
-- Name: joining joining_sire_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.joining
    ADD CONSTRAINT joining_sire_id_fkey FOREIGN KEY (sire_id) REFERENCES public.animal(id);


--
-- Name: mail mail_asked_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.mail
    ADD CONSTRAINT mail_asked_by_fkey FOREIGN KEY (asked_by) REFERENCES public.farm_user(id);


--
-- Name: mail mail_campaign_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.mail
    ADD CONSTRAINT mail_campaign_id_fkey FOREIGN KEY (campaign_id) REFERENCES public.campaign(id) ON DELETE SET NULL;


--
-- Name: mail mail_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.mail
    ADD CONSTRAINT mail_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: mail mail_invoice_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.mail
    ADD CONSTRAINT mail_invoice_id_fkey FOREIGN KEY (invoice_id) REFERENCES public.invoice(id) ON DELETE SET NULL;


--
-- Name: mail mail_order_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.mail
    ADD CONSTRAINT mail_order_id_fkey FOREIGN KEY (order_id) REFERENCES public.customer_order(id) ON DELETE SET NULL;


--
-- Name: mail mail_payment_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.mail
    ADD CONSTRAINT mail_payment_id_fkey FOREIGN KEY (payment_id) REFERENCES public.order_payment(id) ON DELETE SET NULL;


--
-- Name: mail mail_subscriber_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.mail
    ADD CONSTRAINT mail_subscriber_id_fkey FOREIGN KEY (subscriber_id) REFERENCES public.subscriber(id) ON DELETE SET NULL;


--
-- Name: order_line order_line_butcher_comment_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.order_line
    ADD CONSTRAINT order_line_butcher_comment_by_fkey FOREIGN KEY (butcher_comment_by) REFERENCES public.farm_user(id) ON DELETE SET NULL;


--
-- Name: order_line order_line_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.order_line
    ADD CONSTRAINT order_line_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: order_line order_line_order_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.order_line
    ADD CONSTRAINT order_line_order_id_fkey FOREIGN KEY (order_id) REFERENCES public.customer_order(id) ON DELETE CASCADE;


--
-- Name: order_line order_line_product_option_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.order_line
    ADD CONSTRAINT order_line_product_option_id_fkey FOREIGN KEY (product_option_id) REFERENCES public.product_option(id);


--
-- Name: order_payment order_payment_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.order_payment
    ADD CONSTRAINT order_payment_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: order_payment order_payment_order_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.order_payment
    ADD CONSTRAINT order_payment_order_id_fkey FOREIGN KEY (order_id) REFERENCES public.customer_order(id);


--
-- Name: order_payment order_payment_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.order_payment
    ADD CONSTRAINT order_payment_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.farm_user(id);


--
-- Name: paddock paddock_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paddock
    ADD CONSTRAINT paddock_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: paddock_geometry_log paddock_geometry_log_changed_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paddock_geometry_log
    ADD CONSTRAINT paddock_geometry_log_changed_by_fkey FOREIGN KEY (changed_by) REFERENCES public.farm_user(id);


--
-- Name: paddock_geometry_log paddock_geometry_log_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paddock_geometry_log
    ADD CONSTRAINT paddock_geometry_log_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: paddock_geometry_log paddock_geometry_log_paddock_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paddock_geometry_log
    ADD CONSTRAINT paddock_geometry_log_paddock_id_fkey FOREIGN KEY (paddock_id) REFERENCES public.paddock(id) ON DELETE CASCADE;


--
-- Name: paddock_lineage paddock_lineage_child_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paddock_lineage
    ADD CONSTRAINT paddock_lineage_child_id_fkey FOREIGN KEY (child_id) REFERENCES public.paddock(id) ON DELETE RESTRICT;


--
-- Name: paddock_lineage paddock_lineage_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paddock_lineage
    ADD CONSTRAINT paddock_lineage_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: paddock_lineage paddock_lineage_parent_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paddock_lineage
    ADD CONSTRAINT paddock_lineage_parent_id_fkey FOREIGN KEY (parent_id) REFERENCES public.paddock(id) ON DELETE RESTRICT;


--
-- Name: paddock_lineage paddock_lineage_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paddock_lineage
    ADD CONSTRAINT paddock_lineage_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.farm_user(id);


--
-- Name: paddock paddock_property_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paddock
    ADD CONSTRAINT paddock_property_id_fkey FOREIGN KEY (property_id) REFERENCES public.property(id);


--
-- Name: paddock paddock_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paddock
    ADD CONSTRAINT paddock_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.farm_user(id);


--
-- Name: paddock_stay paddock_stay_animal_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paddock_stay
    ADD CONSTRAINT paddock_stay_animal_id_fkey FOREIGN KEY (animal_id) REFERENCES public.animal(id) ON DELETE CASCADE;


--
-- Name: paddock_stay paddock_stay_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paddock_stay
    ADD CONSTRAINT paddock_stay_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: paddock_stay paddock_stay_paddock_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paddock_stay
    ADD CONSTRAINT paddock_stay_paddock_id_fkey FOREIGN KEY (paddock_id) REFERENCES public.paddock(id) ON DELETE RESTRICT;


--
-- Name: paddock_stay paddock_stay_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.paddock_stay
    ADD CONSTRAINT paddock_stay_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.farm_user(id);


--
-- Name: past_order past_order_customer_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.past_order
    ADD CONSTRAINT past_order_customer_id_fkey FOREIGN KEY (customer_id) REFERENCES public.customer(id) ON DELETE SET NULL;


--
-- Name: past_order past_order_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.past_order
    ADD CONSTRAINT past_order_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: planned_joining planned_joining_ai_semen_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.planned_joining
    ADD CONSTRAINT planned_joining_ai_semen_id_fkey FOREIGN KEY (ai_semen_id) REFERENCES public.ai_semen(id);


--
-- Name: planned_joining planned_joining_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.planned_joining
    ADD CONSTRAINT planned_joining_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.farm_user(id);


--
-- Name: planned_joining planned_joining_dam_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.planned_joining
    ADD CONSTRAINT planned_joining_dam_id_fkey FOREIGN KEY (dam_id) REFERENCES public.animal(id) ON DELETE CASCADE;


--
-- Name: planned_joining planned_joining_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.planned_joining
    ADD CONSTRAINT planned_joining_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: planned_joining planned_joining_joining_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.planned_joining
    ADD CONSTRAINT planned_joining_joining_id_fkey FOREIGN KEY (joining_id) REFERENCES public.joining(id) ON DELETE SET NULL;


--
-- Name: planned_joining planned_joining_paddock_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.planned_joining
    ADD CONSTRAINT planned_joining_paddock_id_fkey FOREIGN KEY (paddock_id) REFERENCES public.paddock(id);


--
-- Name: planned_joining planned_joining_sire_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.planned_joining
    ADD CONSTRAINT planned_joining_sire_id_fkey FOREIGN KEY (sire_id) REFERENCES public.animal(id);


--
-- Name: product product_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.product
    ADD CONSTRAINT product_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: product_option product_option_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.product_option
    ADD CONSTRAINT product_option_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: product_option product_option_product_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.product_option
    ADD CONSTRAINT product_option_product_id_fkey FOREIGN KEY (product_id) REFERENCES public.product(id) ON DELETE CASCADE;


--
-- Name: property property_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.property
    ADD CONSTRAINT property_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: record_change_log record_change_log_changed_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.record_change_log
    ADD CONSTRAINT record_change_log_changed_by_fkey FOREIGN KEY (changed_by) REFERENCES public.farm_user(id);


--
-- Name: record_change_log record_change_log_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.record_change_log
    ADD CONSTRAINT record_change_log_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: shearing_animal shearing_animal_animal_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.shearing_animal
    ADD CONSTRAINT shearing_animal_animal_id_fkey FOREIGN KEY (animal_id) REFERENCES public.animal(id) ON DELETE CASCADE;


--
-- Name: shearing_animal shearing_animal_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.shearing_animal
    ADD CONSTRAINT shearing_animal_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: shearing_animal shearing_animal_shearing_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.shearing_animal
    ADD CONSTRAINT shearing_animal_shearing_id_fkey FOREIGN KEY (shearing_id) REFERENCES public.shearing(id) ON DELETE CASCADE;


--
-- Name: shearing shearing_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.shearing
    ADD CONSTRAINT shearing_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: shearing shearing_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.shearing
    ADD CONSTRAINT shearing_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.farm_user(id);


--
-- Name: spray_event spray_event_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.spray_event
    ADD CONSTRAINT spray_event_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: spray_event spray_event_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.spray_event
    ADD CONSTRAINT spray_event_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.farm_user(id);


--
-- Name: spray_paddock spray_paddock_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.spray_paddock
    ADD CONSTRAINT spray_paddock_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: spray_paddock spray_paddock_paddock_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.spray_paddock
    ADD CONSTRAINT spray_paddock_paddock_id_fkey FOREIGN KEY (paddock_id) REFERENCES public.paddock(id) ON DELETE RESTRICT;


--
-- Name: spray_paddock spray_paddock_spray_event_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.spray_paddock
    ADD CONSTRAINT spray_paddock_spray_event_id_fkey FOREIGN KEY (spray_event_id) REFERENCES public.spray_event(id) ON DELETE CASCADE;


--
-- Name: spray_product spray_product_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.spray_product
    ADD CONSTRAINT spray_product_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: spray_product spray_product_spray_event_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.spray_product
    ADD CONSTRAINT spray_product_spray_event_id_fkey FOREIGN KEY (spray_event_id) REFERENCES public.spray_event(id) ON DELETE CASCADE;


--
-- Name: subscriber subscriber_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.subscriber
    ADD CONSTRAINT subscriber_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: subscriber subscriber_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.subscriber
    ADD CONSTRAINT subscriber_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.farm_user(id);


--
-- Name: treatment_animal treatment_animal_animal_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.treatment_animal
    ADD CONSTRAINT treatment_animal_animal_id_fkey FOREIGN KEY (animal_id) REFERENCES public.animal(id) ON DELETE CASCADE;


--
-- Name: treatment_animal treatment_animal_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.treatment_animal
    ADD CONSTRAINT treatment_animal_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: treatment_animal treatment_animal_treatment_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.treatment_animal
    ADD CONSTRAINT treatment_animal_treatment_id_fkey FOREIGN KEY (treatment_id) REFERENCES public.treatment(id) ON DELETE CASCADE;


--
-- Name: treatment treatment_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.treatment
    ADD CONSTRAINT treatment_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: treatment treatment_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.treatment
    ADD CONSTRAINT treatment_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.farm_user(id);


--
-- Name: user_pref user_pref_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_pref
    ADD CONSTRAINT user_pref_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.farm_user(id) ON DELETE CASCADE;


--
-- Name: weight_event weight_event_animal_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.weight_event
    ADD CONSTRAINT weight_event_animal_id_fkey FOREIGN KEY (animal_id) REFERENCES public.animal(id) ON DELETE CASCADE;


--
-- Name: weight_event weight_event_farm_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.weight_event
    ADD CONSTRAINT weight_event_farm_id_fkey FOREIGN KEY (farm_id) REFERENCES public.farm(id);


--
-- Name: weight_event weight_event_recorded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.weight_event
    ADD CONSTRAINT weight_event_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.farm_user(id);


--
-- Name: ai_semen; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ai_semen ENABLE ROW LEVEL SECURITY;

--
-- Name: ai_semen ai_semen_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY ai_semen_delete ON public.ai_semen FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: ai_semen ai_semen_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY ai_semen_insert ON public.ai_semen FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: ai_semen ai_semen_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY ai_semen_read ON public.ai_semen FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: ai_semen ai_semen_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY ai_semen_update ON public.ai_semen FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: animal; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.animal ENABLE ROW LEVEL SECURITY;

--
-- Name: animal animal_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY animal_delete ON public.animal FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: animal animal_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY animal_insert ON public.animal FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write) AND ((property_id IS NULL) OR (EXISTS ( SELECT 1
   FROM public.property p
  WHERE (p.id = animal.property_id)))) AND ((origin_property_id IS NULL) OR (EXISTS ( SELECT 1
   FROM public.property p
  WHERE (p.id = animal.origin_property_id))))));


--
-- Name: animal animal_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY animal_read ON public.animal FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: animal_status; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.animal_status ENABLE ROW LEVEL SECURITY;

--
-- Name: animal_status animal_status_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY animal_status_delete ON public.animal_status FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: animal_status animal_status_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY animal_status_insert ON public.animal_status FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: animal_status animal_status_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY animal_status_read ON public.animal_status FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: animal_status animal_status_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY animal_status_update ON public.animal_status FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: animal animal_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY animal_update ON public.animal FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write) AND ((property_id IS NULL) OR (EXISTS ( SELECT 1
   FROM public.property p
  WHERE (p.id = animal.property_id)))) AND ((origin_property_id IS NULL) OR (EXISTS ( SELECT 1
   FROM public.property p
  WHERE (p.id = animal.origin_property_id))))));


--
-- Name: asbv; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.asbv ENABLE ROW LEVEL SECURITY;

--
-- Name: asbv asbv_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY asbv_delete ON public.asbv FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: asbv asbv_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY asbv_insert ON public.asbv FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: asbv asbv_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY asbv_read ON public.asbv FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: asbv_run; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.asbv_run ENABLE ROW LEVEL SECURITY;

--
-- Name: asbv_run asbv_run_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY asbv_run_delete ON public.asbv_run FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: asbv_run asbv_run_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY asbv_run_insert ON public.asbv_run FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: asbv_run asbv_run_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY asbv_run_read ON public.asbv_run FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: asbv_run asbv_run_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY asbv_run_update ON public.asbv_run FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: asbv asbv_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY asbv_update ON public.asbv FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: calving; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.calving ENABLE ROW LEVEL SECURITY;

--
-- Name: calving calving_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY calving_delete ON public.calving FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: calving calving_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY calving_insert ON public.calving FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: calving calving_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY calving_read ON public.calving FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: calving calving_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY calving_update ON public.calving FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: campaign; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.campaign ENABLE ROW LEVEL SECURITY;

--
-- Name: campaign campaign_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY campaign_delete ON public.campaign FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write) AND (status = 'draft'::text)));


--
-- Name: campaign campaign_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY campaign_insert ON public.campaign FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write) AND (status = 'draft'::text)));


--
-- Name: campaign campaign_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY campaign_read ON public.campaign FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: campaign campaign_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY campaign_update ON public.campaign FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write) AND (status = 'draft'::text))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write) AND (status = 'draft'::text)));


--
-- Name: consignment; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.consignment ENABLE ROW LEVEL SECURITY;

--
-- Name: consignment_animal; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.consignment_animal ENABLE ROW LEVEL SECURITY;

--
-- Name: consignment_animal consignment_animal_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY consignment_animal_delete ON public.consignment_animal FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: consignment_animal consignment_animal_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY consignment_animal_insert ON public.consignment_animal FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: consignment_animal consignment_animal_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY consignment_animal_read ON public.consignment_animal FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: consignment_animal consignment_animal_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY consignment_animal_update ON public.consignment_animal FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: consignment consignment_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY consignment_delete ON public.consignment FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: consignment consignment_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY consignment_insert ON public.consignment FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: consignment consignment_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY consignment_read ON public.consignment FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: consignment consignment_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY consignment_update ON public.consignment FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: cryo_txn; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.cryo_txn ENABLE ROW LEVEL SECURITY;

--
-- Name: cryo_txn cryo_txn_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY cryo_txn_delete ON public.cryo_txn FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: cryo_txn cryo_txn_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY cryo_txn_insert ON public.cryo_txn FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: cryo_txn cryo_txn_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY cryo_txn_read ON public.cryo_txn FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: cryo_txn cryo_txn_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY cryo_txn_update ON public.cryo_txn FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: customer; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.customer ENABLE ROW LEVEL SECURITY;

--
-- Name: customer customer_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY customer_delete ON public.customer FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: customer customer_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY customer_insert ON public.customer FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: customer_order; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.customer_order ENABLE ROW LEVEL SECURITY;

--
-- Name: customer_order customer_order_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY customer_order_delete ON public.customer_order FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: customer_order customer_order_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY customer_order_insert ON public.customer_order FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: customer_order customer_order_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY customer_order_read ON public.customer_order FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: customer_order customer_order_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY customer_order_update ON public.customer_order FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: customer customer_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY customer_read ON public.customer FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: customer customer_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY customer_update ON public.customer FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: delivery_rate; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.delivery_rate ENABLE ROW LEVEL SECURITY;

--
-- Name: delivery_rate delivery_rate_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY delivery_rate_read ON public.delivery_rate FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND public.can_read()));


--
-- Name: delivery_rate delivery_rate_write; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY delivery_rate_write ON public.delivery_rate TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (public.my_role() = 'owner'::public.farm_role_t))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (public.my_role() = 'owner'::public.farm_role_t)));


--
-- Name: delivery_zone; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.delivery_zone ENABLE ROW LEVEL SECURITY;

--
-- Name: delivery_zone delivery_zone_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY delivery_zone_delete ON public.delivery_zone FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: delivery_zone delivery_zone_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY delivery_zone_insert ON public.delivery_zone FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: delivery_zone delivery_zone_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY delivery_zone_read ON public.delivery_zone FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: delivery_zone delivery_zone_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY delivery_zone_update ON public.delivery_zone FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: embryo; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.embryo ENABLE ROW LEVEL SECURITY;

--
-- Name: embryo embryo_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY embryo_delete ON public.embryo FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: embryo embryo_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY embryo_insert ON public.embryo FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: embryo embryo_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY embryo_read ON public.embryo FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: embryo embryo_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY embryo_update ON public.embryo FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: expected_calving; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.expected_calving ENABLE ROW LEVEL SECURITY;

--
-- Name: expected_calving expected_calving_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY expected_calving_delete ON public.expected_calving FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: expected_calving expected_calving_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY expected_calving_insert ON public.expected_calving FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: expected_calving expected_calving_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY expected_calving_read ON public.expected_calving FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: expected_calving expected_calving_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY expected_calving_update ON public.expected_calving FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: farm; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.farm ENABLE ROW LEVEL SECURITY;

--
-- Name: farm_business; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.farm_business ENABLE ROW LEVEL SECURITY;

--
-- Name: farm_business farm_business_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY farm_business_read ON public.farm_business FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: farm_business farm_business_write; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY farm_business_write ON public.farm_business TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: farm_member; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.farm_member ENABLE ROW LEVEL SECURITY;

--
-- Name: farm_member farm_member_manage; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY farm_member_manage ON public.farm_member TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: farm_member farm_member_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY farm_member_read ON public.farm_member FOR SELECT TO authenticated USING (((user_id = auth.uid()) OR ((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read))));


--
-- Name: farm farm_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY farm_read ON public.farm FOR SELECT TO authenticated USING (((id = ( SELECT public.current_farm() AS current_farm)) OR (EXISTS ( SELECT 1
   FROM public.farm_member m
  WHERE ((m.farm_id = farm.id) AND (m.user_id = auth.uid()) AND m.active)))));


--
-- Name: farm farm_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY farm_update ON public.farm FOR UPDATE TO authenticated USING (((id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t))) WITH CHECK (((id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: farm_user; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.farm_user ENABLE ROW LEVEL SECURITY;

--
-- Name: farm_user farm_user_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY farm_user_read ON public.farm_user FOR SELECT TO authenticated USING (((id = auth.uid()) OR (( SELECT public.can_read() AS can_read) AND (EXISTS ( SELECT 1
   FROM public.farm_member m
  WHERE ((m.user_id = farm_user.id) AND (m.farm_id = ( SELECT public.current_farm() AS current_farm))))))));


--
-- Name: farm_user farm_user_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY farm_user_update ON public.farm_user FOR UPDATE TO authenticated USING (((id = auth.uid()) OR ((( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t) AND (EXISTS ( SELECT 1
   FROM public.farm_member m
  WHERE ((m.user_id = farm_user.id) AND (m.farm_id = ( SELECT public.current_farm() AS current_farm)))))))) WITH CHECK (((id = auth.uid()) OR ((( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t) AND (EXISTS ( SELECT 1
   FROM public.farm_member m
  WHERE ((m.user_id = farm_user.id) AND (m.farm_id = ( SELECT public.current_farm() AS current_farm))))))));


--
-- Name: feed_adjustment; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.feed_adjustment ENABLE ROW LEVEL SECURITY;

--
-- Name: feed_adjustment feed_adjustment_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feed_adjustment_delete ON public.feed_adjustment FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: feed_adjustment feed_adjustment_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feed_adjustment_insert ON public.feed_adjustment FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: feed_adjustment feed_adjustment_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feed_adjustment_read ON public.feed_adjustment FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: feed_adjustment feed_adjustment_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feed_adjustment_update ON public.feed_adjustment FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: feed_event; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.feed_event ENABLE ROW LEVEL SECURITY;

--
-- Name: feed_event_animal; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.feed_event_animal ENABLE ROW LEVEL SECURITY;

--
-- Name: feed_event_animal feed_event_animal_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feed_event_animal_delete ON public.feed_event_animal FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: feed_event_animal feed_event_animal_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feed_event_animal_insert ON public.feed_event_animal FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: feed_event_animal feed_event_animal_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feed_event_animal_read ON public.feed_event_animal FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: feed_event_animal feed_event_animal_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feed_event_animal_update ON public.feed_event_animal FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: feed_event feed_event_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feed_event_delete ON public.feed_event FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: feed_event feed_event_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feed_event_insert ON public.feed_event FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: feed_event feed_event_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feed_event_read ON public.feed_event FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: feed_event_ref; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.feed_event_ref ENABLE ROW LEVEL SECURITY;

--
-- Name: feed_event_ref feed_event_ref_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feed_event_ref_delete ON public.feed_event_ref FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: feed_event_ref feed_event_ref_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feed_event_ref_insert ON public.feed_event_ref FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: feed_event_ref feed_event_ref_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feed_event_ref_read ON public.feed_event_ref FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: feed_event_ref feed_event_ref_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feed_event_ref_update ON public.feed_event_ref FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: feed_event feed_event_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feed_event_update ON public.feed_event FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: feed_source; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.feed_source ENABLE ROW LEVEL SECURITY;

--
-- Name: feed_source feed_source_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feed_source_delete ON public.feed_source FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: feed_source feed_source_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feed_source_insert ON public.feed_source FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: feed_source feed_source_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feed_source_read ON public.feed_source FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: feed_source feed_source_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY feed_source_update ON public.feed_source FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: harvest; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.harvest ENABLE ROW LEVEL SECURITY;

--
-- Name: harvest harvest_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY harvest_delete ON public.harvest FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: harvest harvest_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY harvest_insert ON public.harvest FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: harvest harvest_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY harvest_read ON public.harvest FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: harvest harvest_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY harvest_update ON public.harvest FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: heartbeat; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.heartbeat ENABLE ROW LEVEL SECURITY;

--
-- Name: heartbeat heartbeat_anon; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY heartbeat_anon ON public.heartbeat FOR SELECT TO authenticated, anon USING (true);


--
-- Name: heritage; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.heritage ENABLE ROW LEVEL SECURITY;

--
-- Name: heritage heritage_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY heritage_delete ON public.heritage FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: heritage heritage_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY heritage_insert ON public.heritage FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: heritage heritage_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY heritage_read ON public.heritage FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: heritage heritage_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY heritage_update ON public.heritage FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: invoice; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.invoice ENABLE ROW LEVEL SECURITY;

--
-- Name: invoice invoice_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY invoice_delete ON public.invoice FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: invoice invoice_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY invoice_insert ON public.invoice FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: invoice_line; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.invoice_line ENABLE ROW LEVEL SECURITY;

--
-- Name: invoice_line invoice_line_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY invoice_line_delete ON public.invoice_line FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: invoice_line invoice_line_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY invoice_line_insert ON public.invoice_line FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: invoice_line invoice_line_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY invoice_line_read ON public.invoice_line FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: invoice_line invoice_line_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY invoice_line_update ON public.invoice_line FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: invoice invoice_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY invoice_read ON public.invoice FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: invoice invoice_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY invoice_update ON public.invoice FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: joining; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.joining ENABLE ROW LEVEL SECURITY;

--
-- Name: joining joining_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY joining_delete ON public.joining FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: joining joining_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY joining_insert ON public.joining FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: joining joining_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY joining_read ON public.joining FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: joining joining_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY joining_update ON public.joining FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: mail; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.mail ENABLE ROW LEVEL SECURITY;

--
-- Name: mail mail_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY mail_read ON public.mail FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: order_line; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.order_line ENABLE ROW LEVEL SECURITY;

--
-- Name: order_line order_line_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY order_line_delete ON public.order_line FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: order_line order_line_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY order_line_insert ON public.order_line FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: order_line order_line_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY order_line_read ON public.order_line FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: order_line order_line_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY order_line_update ON public.order_line FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: order_payment; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.order_payment ENABLE ROW LEVEL SECURITY;

--
-- Name: order_payment order_payment_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY order_payment_delete ON public.order_payment FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: order_payment order_payment_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY order_payment_insert ON public.order_payment FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: order_payment order_payment_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY order_payment_read ON public.order_payment FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: order_payment order_payment_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY order_payment_update ON public.order_payment FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: paddock; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.paddock ENABLE ROW LEVEL SECURITY;

--
-- Name: paddock paddock_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY paddock_delete ON public.paddock FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: paddock_geometry_log; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.paddock_geometry_log ENABLE ROW LEVEL SECURITY;

--
-- Name: paddock_geometry_log paddock_geometry_log_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY paddock_geometry_log_delete ON public.paddock_geometry_log FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: paddock_geometry_log paddock_geometry_log_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY paddock_geometry_log_insert ON public.paddock_geometry_log FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: paddock_geometry_log paddock_geometry_log_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY paddock_geometry_log_read ON public.paddock_geometry_log FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: paddock paddock_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY paddock_insert ON public.paddock FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write) AND ((property_id IS NULL) OR (EXISTS ( SELECT 1
   FROM public.property p
  WHERE (p.id = paddock.property_id))))));


--
-- Name: paddock_lineage; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.paddock_lineage ENABLE ROW LEVEL SECURITY;

--
-- Name: paddock_lineage paddock_lineage_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY paddock_lineage_delete ON public.paddock_lineage FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: paddock_lineage paddock_lineage_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY paddock_lineage_insert ON public.paddock_lineage FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: paddock_lineage paddock_lineage_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY paddock_lineage_read ON public.paddock_lineage FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: paddock paddock_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY paddock_read ON public.paddock FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: paddock_stay; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.paddock_stay ENABLE ROW LEVEL SECURITY;

--
-- Name: paddock_stay paddock_stay_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY paddock_stay_delete ON public.paddock_stay FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: paddock_stay paddock_stay_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY paddock_stay_insert ON public.paddock_stay FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: paddock_stay paddock_stay_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY paddock_stay_read ON public.paddock_stay FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: paddock_stay paddock_stay_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY paddock_stay_update ON public.paddock_stay FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: paddock paddock_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY paddock_update ON public.paddock FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write) AND ((property_id IS NULL) OR (EXISTS ( SELECT 1
   FROM public.property p
  WHERE (p.id = paddock.property_id))))));


--
-- Name: past_order; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.past_order ENABLE ROW LEVEL SECURITY;

--
-- Name: past_order past_order_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY past_order_delete ON public.past_order FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: past_order past_order_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY past_order_insert ON public.past_order FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: past_order past_order_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY past_order_read ON public.past_order FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: past_order past_order_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY past_order_update ON public.past_order FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: planned_joining; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.planned_joining ENABLE ROW LEVEL SECURITY;

--
-- Name: planned_joining planned_joining_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY planned_joining_delete ON public.planned_joining FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: planned_joining planned_joining_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY planned_joining_insert ON public.planned_joining FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: planned_joining planned_joining_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY planned_joining_read ON public.planned_joining FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: planned_joining planned_joining_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY planned_joining_update ON public.planned_joining FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: product; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.product ENABLE ROW LEVEL SECURITY;

--
-- Name: product product_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY product_delete ON public.product FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: product product_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY product_insert ON public.product FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: product_option; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.product_option ENABLE ROW LEVEL SECURITY;

--
-- Name: product_option product_option_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY product_option_delete ON public.product_option FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: product_option product_option_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY product_option_insert ON public.product_option FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: product_option product_option_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY product_option_read ON public.product_option FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: product_option product_option_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY product_option_update ON public.product_option FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: product product_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY product_read ON public.product FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: product product_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY product_update ON public.product FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: property; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.property ENABLE ROW LEVEL SECURITY;

--
-- Name: property property_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY property_delete ON public.property FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: property property_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY property_insert ON public.property FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: property property_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY property_read ON public.property FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: property property_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY property_update ON public.property FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: record_change_log; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.record_change_log ENABLE ROW LEVEL SECURITY;

--
-- Name: record_change_log record_change_log_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY record_change_log_read ON public.record_change_log FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: shearing; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.shearing ENABLE ROW LEVEL SECURITY;

--
-- Name: shearing_animal; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.shearing_animal ENABLE ROW LEVEL SECURITY;

--
-- Name: shearing_animal shearing_animal_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY shearing_animal_delete ON public.shearing_animal FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: shearing_animal shearing_animal_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY shearing_animal_insert ON public.shearing_animal FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: shearing_animal shearing_animal_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY shearing_animal_read ON public.shearing_animal FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: shearing_animal shearing_animal_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY shearing_animal_update ON public.shearing_animal FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: shearing shearing_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY shearing_delete ON public.shearing FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: shearing shearing_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY shearing_insert ON public.shearing FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: shearing shearing_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY shearing_read ON public.shearing FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: shearing shearing_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY shearing_update ON public.shearing FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: spray_event; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.spray_event ENABLE ROW LEVEL SECURITY;

--
-- Name: spray_event spray_event_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY spray_event_delete ON public.spray_event FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: spray_event spray_event_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY spray_event_insert ON public.spray_event FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: spray_event spray_event_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY spray_event_read ON public.spray_event FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: spray_event spray_event_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY spray_event_update ON public.spray_event FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: spray_paddock; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.spray_paddock ENABLE ROW LEVEL SECURITY;

--
-- Name: spray_paddock spray_paddock_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY spray_paddock_delete ON public.spray_paddock FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: spray_paddock spray_paddock_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY spray_paddock_insert ON public.spray_paddock FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: spray_paddock spray_paddock_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY spray_paddock_read ON public.spray_paddock FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: spray_paddock spray_paddock_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY spray_paddock_update ON public.spray_paddock FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: spray_product; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.spray_product ENABLE ROW LEVEL SECURITY;

--
-- Name: spray_product spray_product_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY spray_product_delete ON public.spray_product FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: spray_product spray_product_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY spray_product_insert ON public.spray_product FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: spray_product spray_product_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY spray_product_read ON public.spray_product FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: spray_product spray_product_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY spray_product_update ON public.spray_product FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: subscriber; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.subscriber ENABLE ROW LEVEL SECURITY;

--
-- Name: subscriber subscriber_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY subscriber_delete ON public.subscriber FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: subscriber subscriber_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY subscriber_insert ON public.subscriber FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: subscriber subscriber_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY subscriber_read ON public.subscriber FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: subscriber subscriber_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY subscriber_update ON public.subscriber FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: treatment; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.treatment ENABLE ROW LEVEL SECURITY;

--
-- Name: treatment_animal; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.treatment_animal ENABLE ROW LEVEL SECURITY;

--
-- Name: treatment_animal treatment_animal_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY treatment_animal_delete ON public.treatment_animal FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: treatment_animal treatment_animal_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY treatment_animal_insert ON public.treatment_animal FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: treatment_animal treatment_animal_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY treatment_animal_read ON public.treatment_animal FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: treatment_animal treatment_animal_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY treatment_animal_update ON public.treatment_animal FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: treatment treatment_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY treatment_delete ON public.treatment FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: treatment treatment_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY treatment_insert ON public.treatment FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: treatment treatment_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY treatment_read ON public.treatment FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: treatment treatment_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY treatment_update ON public.treatment FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: user_pref; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.user_pref ENABLE ROW LEVEL SECURITY;

--
-- Name: user_pref user_pref_own; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY user_pref_own ON public.user_pref TO authenticated USING ((user_id = auth.uid())) WITH CHECK ((user_id = auth.uid()));


--
-- Name: weight_event; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.weight_event ENABLE ROW LEVEL SECURITY;

--
-- Name: weight_event weight_event_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY weight_event_delete ON public.weight_event FOR DELETE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND (( SELECT public.my_role() AS my_role) = 'owner'::public.farm_role_t)));


--
-- Name: weight_event weight_event_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY weight_event_insert ON public.weight_event FOR INSERT TO authenticated WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- Name: weight_event weight_event_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY weight_event_read ON public.weight_event FOR SELECT TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_read() AS can_read)));


--
-- Name: weight_event weight_event_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY weight_event_update ON public.weight_event FOR UPDATE TO authenticated USING (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write))) WITH CHECK (((farm_id = ( SELECT public.current_farm() AS current_farm)) AND ( SELECT public.can_write() AS can_write)));


--
-- PostgreSQL database dump complete
--

\unrestrict l3bgJGrDUd8HXv1SBytoJb0TdxwiwlAU0d3uAcfouoeBobSxONBFpuKZ7rClflx

