-- ============================================================
-- 91. What the carrier charges, and whether a delivery is to a home
--     or a business.
--
-- A delivery's fee was typed on its order once the carrier's bill was
-- in. Before that there was no figure at all: an invoice could only say
-- delivery was still to come, and a harvest's summary could only say
-- how many deliveries had no fee.
--
-- The carrier quotes by a short card, the same for every delivery: a
-- price for a home and a price for a business, each covering so many
-- cartons with a charge for each one over; a price a carton for the
-- interstate leg; one collection from the butcher a harvest; and a fuel
-- levy on the lot. farm_business holds that card (carrier_*), typed in
-- Sales -> Settings like the rest of what the farm trades on, never in
-- the repo. Sales works an estimate out of it for each delivery
-- (public/sales.html, carrierEstimate) and offers it; the fee is still
-- what is typed on the order.
--
-- One price for a home and one for a business, wherever it is going:
-- the card has zones, and when the farm has the carrier's prices for
-- more than one of them this wants a table of its own.
--
-- The carrier's price turns on home or business, which was only on the
-- order (ship_type). customer.delivery_type says it of the customer, so
-- a new order for them starts out right. Blank is a home.
--
-- v_customer carries delivery_type, at the end.
-- ============================================================

alter table farm_business
  add column if not exists carrier_pickup_cents            int check (carrier_pickup_cents >= 0),
  add column if not exists carrier_home_cents              int check (carrier_home_cents >= 0),
  add column if not exists carrier_home_cartons            int check (carrier_home_cartons > 0),
  add column if not exists carrier_business_cents          int check (carrier_business_cents >= 0),
  add column if not exists carrier_business_cartons        int check (carrier_business_cartons > 0),
  add column if not exists carrier_extra_carton_cents      int check (carrier_extra_carton_cents >= 0),
  add column if not exists carrier_interstate_carton_cents int check (carrier_interstate_carton_cents >= 0),
  add column if not exists carrier_fuel_levy_pct           numeric(5,2) check (carrier_fuel_levy_pct >= 0 and carrier_fuel_levy_pct <= 100),
  add column if not exists carrier_rates_note              text;

comment on column farm_business.carrier_pickup_cents is
  'The carrier''s charge to collect a harvest''s cartons from the butcher, ex GST. With the other carrier_* columns, what a delivery is estimated from (91).';
comment on column farm_business.carrier_home_cartons is
  'How many cartons the home price covers; each one over is carrier_extra_carton_cents. carrier_business_cartons likewise.';
comment on column farm_business.carrier_interstate_carton_cents is
  'A carton''s interstate leg, on top of the delivery itself, for a place on the carrier''s National schedule.';

alter table customer
  add column if not exists delivery_type text check (delivery_type in ('Residential', 'Business'));

comment on column customer.delivery_type is
  'Whether this customer''s deliveries are to a home or a business, as the carrier prices them. Blank is a home (91).';

-- ------------------------------------------------------------
-- v_customer: as 87, and the delivery type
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
       c.delivery_state, c.delivery_postcode,
       c.delivery_type      -- (91)
  from customer c
  left join lateral (
    select count(*) as orders, max(o.placed_on) as last_order_on,
           sum(o.total_cents) as total_cents, sum(o.due_cents) as due_cents
      from v_order o
     where o.customer_id = c.id and o.status <> 'cancelled') s on true;

notify pgrst, 'reload schema';
