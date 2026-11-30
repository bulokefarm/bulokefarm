-- ============================================================
-- 92. A margin on delivery, and the carrier's bill for a harvest.
--
-- 91 worked out what the carrier should charge for a delivery and
-- offered that as the fee, so delivery came in and went out at the same
-- figure. The farm wants a small margin on delivery.
--
-- farm_business.carrier_margin_pct is that: a percentage added to the
-- carrier's charge to make the price of a delivery. Blank is none.
--
-- With a margin, what customers are charged for delivery is no longer
-- what the carrier is paid, so a harvest needs to know the second.
-- harvest.delivery_cost_cents is the carrier's bill for the harvest's
-- deliveries, ex GST, typed when it comes. Until then Sales takes the
-- fees charged less the margin (public/sales.html, harvestSums).
--
-- Two columns and nothing else: no view is changed. v_harvest does not
-- carry the new one; Sales reads it from harvest, as it does the
-- collection day.
-- ============================================================

alter table farm_business
  add column if not exists carrier_margin_pct numeric(5,2) check (carrier_margin_pct >= 0 and carrier_margin_pct <= 100);

comment on column farm_business.carrier_margin_pct is
  'The farm''s margin on delivery: a percentage added to what the carrier should charge to make the price of a delivery. Blank is none (92).';

alter table harvest
  add column if not exists delivery_cost_cents int check (delivery_cost_cents >= 0);

comment on column harvest.delivery_cost_cents is
  'What the carrier billed for this harvest''s deliveries, ex GST, once the bill is in. Until then its summary takes the fees charged less the margin (92).';

notify pgrst, 'reload schema';
