-- ============================================================
-- 97. Out for delivery, and a receipt for a payment.
--
-- Two things a customer was never told. Between "we have your order"
-- and a carton at the door there was only the invoice; and money paid
-- was acknowledged by nothing but the next invoice owing less.
--
-- Out for delivery
--   customer_order.status gains 'out_for_delivery', between packed and
--   complete: butchered, packed, weighed and with the carrier. It is a
--   delivery's status; a pick-up has no use for it.
--
--   mail_out_for_delivery() writes the email that says so: butchering
--   is complete and the order is on its way, the day it is expected
--   (the day typed on the order, else the carrier's first run, 88; a
--   day already gone is not promised), the tracking link if there is
--   one, where it is going, and what is in it with the packed weights.
--   Nothing about money: that is the invoice's to say. It does not
--   change the order. Sales sets the status and asks for the email, and
--   either can be done without the other.
--
--   An order that is out for delivery has been weighed, so its invoice
--   asks for everything owing, as a complete one's does (89): v_invoice
--   is at the deposit stage until the order is out for delivery or
--   complete. Same columns, replaced whole. No order has the new status
--   yet, so no invoice changes on the day this is run.
--
-- A receipt
--   mail_receipt() writes one for a payment recorded against an order:
--   what was received, when and how; then the order's total, every
--   payment taken off it, and what is left, or "Paid in full". It reads
--   the order as it stands today, as the invoice does. A refund (a
--   negative payment) gets none. mail.payment_id says which payment a
--   receipt was for, so Sales can show which have had one.
--
-- Both are asked for by a person in Sales, like the invoice. Nothing is
-- sent because a status changed or a payment was typed in. mail.kind
-- gains 'delivery' and 'receipt'.
--
-- Safe to run more than once.
-- ============================================================

-- ------------------------------------------------------------
-- The status, and the two kinds of email
-- ------------------------------------------------------------

alter table customer_order drop constraint if exists customer_order_status_check;
alter table customer_order add  constraint customer_order_status_check
  check (status in ('new', 'confirmed', 'packed', 'out_for_delivery', 'complete', 'cancelled'));

comment on column customer_order.status is
  'new: arrived, not yet looked at. confirmed: accepted. packed: weighed and boxed. out_for_delivery: with the carrier (97). complete: collected or delivered. An invoice asks for everything owing once its order is out_for_delivery or complete (89, 97). Whether it is paid is not a status — see v_order.due_cents.';

alter table mail
  add column if not exists payment_id uuid references order_payment(id) on delete set null;

create index if not exists mail_payment_idx on mail (payment_id) where payment_id is not null;

comment on column mail.payment_id is
  'For a receipt: the payment it acknowledges (97).';

alter table mail drop constraint if exists mail_kind_check;
alter table mail add  constraint mail_kind_check
  check (kind in ('order', 'order_notice', 'invoice', 'test', 'campaign', 'delivery', 'receipt'));

-- ------------------------------------------------------------
-- v_invoice: as 89; out for delivery is past the deposit stage too
-- ------------------------------------------------------------

create or replace view v_invoice with (security_invoker = on) as
select i.id, i.farm_id, i.invoice_no, i.order_id, i.customer_id, i.issued_on, i.due_on,
       i.bill_to, i.ship_to, i.ship_on, i.ship_via, i.tracking, i.note, i.sent_on, i.void,
       i.created_at,
       c.name as customer_name, c.email as customer_email,
       order_ref(fb.order_prefix, o.order_no)                     as order_ref,
       coalesce(t.subtotal_cents, 0)::int                         as subtotal_cents,
       coalesce(t.shipping_cents, 0)::int                         as shipping_cents,
       coalesce(t.gst_cents, 0)::int                              as gst_cents,
       (coalesce(t.subtotal_cents, 0) + coalesce(t.shipping_cents, 0)
          + coalesce(t.gst_cents, 0))::int                        as total_cents,
       coalesce(t.net_free_cents, 0)::int                         as net_free_cents,
       coalesce(t.net_taxed_cents, 0)::int                        as net_taxed_cents,
       coalesce(p.paid_cents, 0)::int                             as paid_cents,
       greatest(coalesce(t.subtotal_cents, 0) + coalesce(t.shipping_cents, 0)
          + coalesce(t.gst_cents, 0) - coalesce(p.paid_cents, 0), 0)::int as due_cents,
       -- (89) how far the order has got, and what is asked for now
       o.status                                                   as order_status,
       case when x.deposit then 'deposit' else 'full' end         as stage,
       least(dp.cents, x.total)::int                              as deposit_cents,
       (case when x.deposit then greatest(least(dp.cents, x.total) - x.paid, 0)
             else greatest(x.total - x.paid, 0) end)::int         as due_now_cents,
       (case when x.deposit then greatest(x.total - x.paid, 0) - greatest(least(dp.cents, x.total) - x.paid, 0)
             else 0 end)::int                                     as due_later_cents,
       (o.fulfilment = 'delivery' and coalesce(t.shipping_cents, 0) = 0) as delivery_pending
  from invoice i
  join customer c            on c.id = i.customer_id
  join customer_order o      on o.id = i.order_id
  left join farm_business fb on fb.farm_id = i.farm_id
  left join lateral (
    select sum(round(l.qty * l.rate_cents)) filter (where not l.shipping) as subtotal_cents,
           sum(round(l.qty * l.rate_cents)) filter (where l.shipping)     as shipping_cents,
           sum(round(round(l.qty * l.rate_cents) * l.gst_rate / 100.0))   as gst_cents,
           sum(round(l.qty * l.rate_cents)) filter (where l.gst_rate = 0) as net_free_cents,
           sum(round(l.qty * l.rate_cents)) filter (where l.gst_rate > 0) as net_taxed_cents
      from invoice_line l where l.invoice_id = i.id) t on true
  left join lateral (
    select sum(amount_cents) as paid_cents from order_payment p where p.order_id = i.order_id) p on true
  -- (89) The deposit on what the order holds, as v_order counts it.
  left join lateral (
    select coalesce(sum(l.qty * coalesce(pr.deposit_cents, 0)), 0) as cents
      from order_line l
      left join product_option po on po.id = l.product_option_id
      left join product pr        on pr.id = po.product_id
     where l.order_id = i.order_id) dp on true
  -- (97) The invoice is at the deposit stage while there is a deposit to
  -- ask for and its order is neither out for delivery nor complete: both
  -- of those have been packed and weighed.
  cross join lateral (
    select (coalesce(t.subtotal_cents, 0) + coalesce(t.shipping_cents, 0) + coalesce(t.gst_cents, 0)) as total,
           coalesce(p.paid_cents, 0) as paid,
           (o.status not in ('out_for_delivery', 'complete') and dp.cents > 0) as deposit) x;

-- ------------------------------------------------------------
-- Out for delivery
--
-- The look is the order confirmation's (85): the farm's card, the facts
-- as rows, where it is going in a panel, the order as rows.
-- ------------------------------------------------------------

create or replace function mail_out_for_delivery(p_order uuid, p_to text default null) returns uuid
language plpgsql security definer set search_path = public as $$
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
end $$;

-- ------------------------------------------------------------
-- A receipt
--
-- The look is the invoice's (86): the facts as rows, the sums ranged
-- right with the last one heavy, and whose receipt it is, with the
-- street address and the ABN, as the last lines.
-- ------------------------------------------------------------

create or replace function mail_receipt(p_payment uuid, p_to text default null) returns uuid
language plpgsql security definer set search_path = public as $$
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
end $$;

-- ------------------------------------------------------------
-- Who may ask: whoever records for the farm, as for the invoice
-- ------------------------------------------------------------

revoke execute on function mail_out_for_delivery(uuid, text), mail_receipt(uuid, text) from public, anon;
grant  execute on function mail_out_for_delivery(uuid, text), mail_receipt(uuid, text) to authenticated;

notify pgrst, 'reload schema';
