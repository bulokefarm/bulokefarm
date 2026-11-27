-- ============================================================
-- 84. Delivery dates in the order email are "from" dates.
--
-- The carrier delivers from the harvest's delivery day on, by its run
-- for each area: a box for the Peninsula goes on the Tuesday or the
-- Friday, not on the Saturday the harvest names. The website has said
-- so since 28 November 2026 ("from Sat 5 Dec 2026 (the day depends on
-- your area)"), but the confirmation email went on giving the one day,
-- which a customer reads as the day their box arrives.
--
-- queue_order_mail() is 76's, replaced whole, with those two lines
-- changed and nothing else. An order that has a delivery day of its own
-- (customer_order.deliver_on) still says that day plainly: it is that
-- order's day, not the first one possible. Pick-up lines are unchanged.
-- The function keeps its owner and its grants (service_role only).
-- ============================================================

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
         coalesce(bool_or(l.for_butcher), false)
    into it_t, it_h, v_cut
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
        when h.delivery_on is not null or h.interstate_on is not null then
          btrim(coalesce('Delivery: from ' || day_text(h.delivery_on)
                         || ' (the day depends on your area).', '')
             || coalesce(' Interstate deliveries: from ' || day_text(h.interstate_on) || '.', ''))
        else 'We’ll be in touch to confirm your delivery date.' end
      || case when o.delivery_fee_cents = 0
              then ' The delivery fee depends on where you are and is confirmed on your invoice.'
              else '' end;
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
    hh := mail_frame(o.farm_id,
         p0 || 'Hi ' || html_esc(v_first) || ',</p>'
      || p0 || 'Thank you &mdash; we&rsquo;ve got your order. Your reference is <b>' || html_esc(o.ref) || '</b>.</p>'
      || coalesce('<ul style="margin:0 0 18px;padding-left:20px">' || it_h || '</ul>', '')
      || '<p style="margin:0 0 6px"><b>What happens next</b></p>'
      || '<ol style="margin:0 0 18px;padding-left:20px">'
      || (select string_agg(li || html_esc(x.s) || '</li>', '' order by x.n)
            from unnest(steps) with ordinality as x(s, n)) || '</ol>'
      || coalesce(p0 || '<b>Delivering to</b><br>' || replace(html_esc(addr), E'\n', '<br>') || '</p>', '')
      || coalesce(p0 || '<b>Your note</b><br>'
                     || replace(html_esc(nullif(o.customer_note, '')), E'\n', '<br>') || '</p>', '')
      || p0 || 'Questions? Reply to this email and mention ' || html_esc(o.ref) || '.</p>',
      false);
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
