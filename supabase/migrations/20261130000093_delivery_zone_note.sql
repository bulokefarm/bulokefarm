-- ============================================================
-- 93. The carrier's note on a suburb.
--
-- Blackbird's 2026 schedule has a column the 2024 one did not: beside
-- some suburbs it says something about delivering there. Fifteen in
-- the Portland zone say "2 day lead time".
--
-- delivery_zone.note keeps what it says, as it says it. Nothing is
-- worked out from it: an order's expected day is still the first run
-- on or after the day deliveries start. Sales shows the note where it
-- shows the zone, so whoever is booking the delivery reads it.
--
-- v_delivery_postcode carries the notes of a postcode's suburbs, at
-- the end.
--
-- The schedule itself is seed/buloke/61_delivery_zones.sql, made from
-- the carrier's file by seed/tools/migrate_blackbird_schedule.py. Run
-- this before a file made from the 2026 schedule or later: it names
-- the column.
-- ============================================================

alter table delivery_zone add column if not exists note text;

comment on column delivery_zone.note is
  'What the carrier''s schedule says beside this suburb, as written ("2 day lead time"). Shown, not calculated with (93).';

create or replace view v_delivery_postcode with (security_invoker = on) as
select farm_id, carrier, postcode,
       min(region)                               as region,
       string_agg(distinct zone, ' / ')          as zone,
       string_agg(distinct suburb, ', ')         as suburbs,
       bool_or(mon) as mon, bool_or(tue) as tue, bool_or(wed) as wed,
       bool_or(thu) as thu, bool_or(fri) as fri, bool_or(sat) as sat,
       -- (93) appended
       string_agg(distinct note, '; ')           as note
  from delivery_zone
 group by farm_id, carrier, postcode;

notify pgrst, 'reload schema';
