-- ============================================================
-- 94. What the carrier charges, zone by zone.
--
-- 91 kept one price for a home delivery and one for a business,
-- wherever it was going, because that was all the farm had been quoted
-- this year. The carrier's own rate cards price by zone: a carton to
-- the Mornington Peninsula is not a carton to Melbourne.
--
-- delivery_rate is a zone's own figures, by the carrier's Zone ID as
-- delivery_zone has it: a home delivery, a business delivery, each
-- carton over, and a carton's interstate leg. Any of them may be left
-- blank, and a zone may have no row at all: what is not here is the
-- general figure in farm_business (carrier_*), which is now the
-- fallback and no longer the only price.
--
-- A business delivery to a zone the carrier has only quoted a home
-- price for is estimated as a home delivery there, and Sales says so.
--
-- How many cartons a price covers, the collection from the butcher,
-- the fuel levy and the farm's margin are not a zone's: they stay in
-- farm_business.
--
-- The figures are typed in Sales -> Carrier schedule, by the owner as
-- the letterhead and the general rates are, and are never in the repo.
-- Sales works the estimate out (public/sales.html, carrierEstimate).
-- ============================================================

create table if not exists delivery_rate (
  id                      uuid primary key default gen_random_uuid(),
  farm_id                 uuid not null default current_farm() references farm(id),
  zone                    text not null,                     -- the carrier's Zone ID, as delivery_zone has it
  home_cents              int check (home_cents >= 0),
  business_cents          int check (business_cents >= 0),
  extra_carton_cents      int check (extra_carton_cents >= 0),
  interstate_carton_cents int check (interstate_carton_cents >= 0),
  note                    text                               -- where the figures came from, and when
);
create unique index if not exists delivery_rate_uq on delivery_rate (farm_id, lower(zone));
create index if not exists delivery_rate_farm_idx on delivery_rate (farm_id);

comment on table delivery_rate is
  'What the carrier charges for a delivery to one of its zones, ex GST, where that differs from the general figures in farm_business. Typed in Sales, never in the repo (94).';

alter table delivery_rate enable row level security;

drop policy if exists delivery_rate_read  on delivery_rate;
drop policy if exists delivery_rate_write on delivery_rate;
create policy delivery_rate_read on delivery_rate
  for select to authenticated using (farm_id = (select current_farm()) and can_read());
create policy delivery_rate_write on delivery_rate
  for all to authenticated
  using      (farm_id = (select current_farm()) and my_role() = 'owner')
  with check (farm_id = (select current_farm()) and my_role() = 'owner');

grant select, insert, update, delete on delivery_rate to authenticated;

drop trigger if exists delivery_rate_changed on delivery_rate;
create trigger delivery_rate_changed after update or delete on delivery_rate
  for each row execute function log_record_change();

notify pgrst, 'reload schema';
