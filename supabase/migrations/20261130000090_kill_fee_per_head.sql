-- ============================================================
-- 90. The kill fee is a head.
--
-- harvest.kill_fee_cents was added into a harvest's costs once, as if
-- it were the abattoir's bill for the lot. It is what the abattoir
-- charges for each animal: $44.00 on a harvest of six lambs is $264.00,
-- and the harvest's costs were $220.00 short.
--
-- v_harvest.cost_cents now counts it for every head. A harvest with a
-- kill fee and no head count has no kill cost yet, rather than a wrong
-- one; Sales says the head count is what it is waiting on.
--
-- v_harvest is 70's, replaced whole; nothing else in it changes, and
-- its columns are the ones it had.
-- ============================================================

comment on column harvest.kill_fee_cents is
  'What the abattoir charges to kill one animal. A harvest''s kill cost is this for every head (90).';

create or replace view v_harvest with (security_invoker = on) as
select h.id, h.farm_id, h.code, h.kind, h.title, h.harvest_on, h.butcher_on, h.pickup_on,
       h.delivery_on, h.interstate_on, h.interstate_note, h.butcher_name, h.pickup_place,
       h.pickup_hours, h.status, h.butcher_released_at, h.head, h.live_kg, h.carcass_kg,
       h.retail_ratio, h.capacity_kg, h.kill_fee_cents, h.butcher_rate_cents,
       h.carton_fee_cents, h.other_cost_cents, h.remaining_sheet, h.butcher_note, h.note,
       h.created_at,
       coalesce(h.capacity_kg, round(h.carcass_kg * h.retail_ratio))  as for_sale_kg,
       coalesce(s.orders, 0)::int      as orders,
       coalesce(s.packs, 0)::int       as packs,
       coalesce(s.kg, 0)               as sold_kg,
       coalesce(s.cartons, 0)::int     as cartons,
       coalesce(s.deliveries, 0)::int  as deliveries,
       coalesce(s.total_cents, 0)::int as total_cents,
       coalesce(s.paid_cents, 0)::int  as paid_cents,
       coalesce(s.delivery_fee_cents, 0)::int as delivery_fee_cents,
       -- (90) the kill fee is a head: counted once the head count is in
       (coalesce(h.kill_fee_cents * h.head, 0)
          + round(coalesce(h.butcher_rate_cents, 0) * coalesce(h.carcass_kg, 0))
          + coalesce(h.carton_fee_cents, 0) * coalesce(s.cartons, 0)
          + coalesce(h.other_cost_cents, 0))::int as cost_cents
  from harvest h
  left join lateral (
    select count(*)                                    as orders,
           sum(o.packs)                                as packs,
           sum(o.kg)                                   as kg,
           sum(o.cartons)                              as cartons,
           count(*) filter (where o.fulfilment = 'delivery') as deliveries,
           sum(o.total_cents)                          as total_cents,
           sum(o.paid_cents)                           as paid_cents,
           sum(o.delivery_fee_cents)                   as delivery_fee_cents
      from v_order o
     where o.harvest_id = h.id and o.status <> 'cancelled') s on true;

notify pgrst, 'reload schema';
