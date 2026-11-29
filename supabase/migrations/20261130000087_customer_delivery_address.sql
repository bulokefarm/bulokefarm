-- ============================================================
-- 87. A customer's delivery address.
--
-- A customer had one address, and a delivery went to it unless another
-- was typed on the order. Someone whose boxes always go somewhere else
-- (work, a relative's) had that typed again on every order, and nothing
-- on the customer said so.
--
-- customer.delivery_* is that second address: street, suburb, state and
-- postcode, and optionally who receives it there and their phone. The
-- street is what makes it an address; the rest without one is nothing.
--
-- Where a delivery goes is now, in this order:
--   1. the address typed on the order (ship_street and the rest);
--   2. the customer's delivery address, if they have one;
--   3. the customer's own address.
-- The name and phone follow the address: typed on the order first, then
-- the delivery address's own if that is where it is going, then the
-- customer's. A pick-up is untouched: it is the customer's name, phone
-- and own address, as before.
--
-- An order from the website always has its address typed on it, so the
-- website is untouched too.
--
-- The rule is written in two places and both are replaced here:
--   v_order          to_name, to_phone, to_street ... which the carrier's
--                    manifest, the emails, an invoice's "Ship to" and the
--                    butcher's delivery list all read (70's, columns as
--                    they were);
--   butcher_sheet()  each box's to_name, to_phone and "ship", for its
--                    label (82's, replaced whole).
-- Change one, change the other. Sales has it a third time, to show which
-- address an order is using before it is saved (public/sales.html,
-- shipPick).
--
-- v_customer gains the new columns, at the end.
--
-- Nothing that exists changes until a customer is given a delivery
-- address: every order reads exactly as it did.
-- ============================================================

alter table customer
  add column if not exists delivery_name     text,
  add column if not exists delivery_phone    text,
  add column if not exists delivery_street   text,
  add column if not exists delivery_suburb   text,
  add column if not exists delivery_state    text,
  add column if not exists delivery_postcode text;

comment on column customer.delivery_street is
  'Where this customer''s deliveries go, when not to their own address. With no street there is no delivery address (87).';

-- ------------------------------------------------------------
-- v_order: as 70, with the delivery address between what is typed on
-- the order and the customer's own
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
       case when coalesce(o.ship_street, '') <> '' then o.ship_street   when d.theirs then c.delivery_street   else c.street   end as to_street,
       case when coalesce(o.ship_street, '') <> '' then o.ship_suburb   when d.theirs then c.delivery_suburb   else c.suburb   end as to_suburb,
       case when coalesce(o.ship_street, '') <> '' then o.ship_state    when d.theirs then c.delivery_state    else c.state    end as to_state,
       case when coalesce(o.ship_street, '') <> '' then o.ship_postcode when d.theirs then c.delivery_postcode else c.postcode end as to_postcode,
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
       i.invoices
  from customer_order o
  join customer c            on c.id = o.customer_id
  -- (87) A delivery with no address typed on it, for a customer who has a
  -- delivery address: that is where it goes.
  cross join lateral (select o.fulfilment = 'delivery' and coalesce(o.ship_street, '') = ''
                             and coalesce(c.delivery_street, '') <> '' as theirs) d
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
-- v_customer: as 70, and the delivery address
-- ------------------------------------------------------------

create or replace view v_customer with (security_invoker = on) as
select c.id, c.farm_id, c.name, c.company, c.email, c.phone, c.alt_phone, c.street, c.suburb,
       c.state, c.postcode, c.country, c.abn, c.note, c.source, c.created_at,
       coalesce(s.orders, 0)::int      as orders,
       s.last_order_on,
       coalesce(s.total_cents, 0)::int as total_cents,
       coalesce(s.due_cents, 0)::int   as due_cents,
       -- (87) appended: a view that others read only ever gains columns at the end
       c.delivery_name, c.delivery_phone, c.delivery_street, c.delivery_suburb,
       c.delivery_state, c.delivery_postcode
  from customer c
  left join lateral (
    select count(*) as orders, max(o.placed_on) as last_order_on,
           sum(o.total_cents) as total_cents, sum(o.due_cents) as due_cents
      from v_order o
     where o.customer_id = c.id and o.status <> 'cancelled') s on true;

-- ------------------------------------------------------------
-- butcher_sheet(): as 82; a box going by carrier is addressed by the
-- same rule as v_order
-- ------------------------------------------------------------

create or replace function butcher_sheet(p_harvest uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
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

revoke execute on function butcher_sheet(uuid) from public, anon;
grant  execute on function butcher_sheet(uuid) to authenticated;

notify pgrst, 'reload schema';
