-- ============================================================
-- 89. One invoice an order, and what it asks for depends on how far
--     the order has got.
--
-- An order is paid for in steps: a deposit when it is taken, the rest
-- once it is packed and weighed, and the delivery once the carrier has
-- said what it costs. The invoice asked for the whole estimate from the
-- first day, and the only way to say anything new was to raise another
-- invoice with another number.
--
-- Now the same invoice goes through those stages.
--
--   Deposit    The order is not marked complete and what it holds has a
--              deposit. The invoice asks for the deposit (less anything
--              paid) and shows the rest as owing later.
--   Payment    The order's status is "complete". The invoice asks for
--              everything outstanding, as it always did.
--   Delivery   A delivery whose invoice has no shipping line says that
--              delivery is still to be added. Once the fee is on the
--              order and the invoice is brought up to date, it is a
--              line like any other and the note goes.
--
-- v_invoice says which, in columns added at the end: order_status,
-- stage ('deposit' or 'full'), deposit_cents, due_now_cents (what is
-- asked for now), due_later_cents and delivery_pending. due_cents is
-- still everything outstanding. The stage is read from the order as it
-- is today, so marking an order complete changes what its invoice asks
-- for without anything being pressed.
--
-- issue_invoice() no longer makes a second invoice for an order that
-- has one. If the order has an invoice that is not void, that invoice
-- is brought up to date instead: its lines and where it is going are
-- copied from the order again, and its number, its dates, who it is
-- billed to and its note stay as they are. So it is still a copy that
-- says what the order said when it was last raised or brought up to
-- date, and what each customer was sent is in `mail`, word for word.
-- To have a second invoice, void the first. 70's, replaced whole.
--
-- mail_invoice() asks for what the invoice asks for: "Please pay the
-- deposit of A$120.00", "Deposit due now" and "Balance owing later" in
-- the totals, and the notes under them. For an order marked complete
-- its words are the ones it had. 86's, replaced whole.
-- ============================================================

-- ------------------------------------------------------------
-- v_invoice: as 70, and the stage it is at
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
       -- (89) appended: how far the order has got, and what is asked for now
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
  -- (89) The deposit on what the order holds, as v_order counts it; and the
  -- invoice is at the deposit stage while its order is not marked complete
  -- and there is a deposit to ask for.
  left join lateral (
    select coalesce(sum(l.qty * coalesce(pr.deposit_cents, 0)), 0) as cents
      from order_line l
      left join product_option po on po.id = l.product_option_id
      left join product pr        on pr.id = po.product_id
     where l.order_id = i.order_id) dp on true
  cross join lateral (
    select (coalesce(t.subtotal_cents, 0) + coalesce(t.shipping_cents, 0) + coalesce(t.gst_cents, 0)) as total,
           coalesce(p.paid_cents, 0) as paid,
           (o.status <> 'complete' and dp.cents > 0) as deposit) x;

-- ------------------------------------------------------------
-- issue_invoice(): as 70; an order that has an invoice has it brought
-- up to date instead of getting another
-- ------------------------------------------------------------

create or replace function issue_invoice(p_order uuid) returns uuid
language plpgsql set search_path = public as $$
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

revoke execute on function issue_invoice(uuid) from public, anon;
grant  execute on function issue_invoice(uuid) to authenticated;

-- ------------------------------------------------------------
-- mail_invoice(): as 86; it asks for what the invoice asks for
-- ------------------------------------------------------------

create or replace function mail_invoice(p_invoice uuid, p_to text default null,
                                        p_subject text default null, p_message text default null)
returns uuid
language plpgsql security definer set search_path = public as $$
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
    case when i.delivery_pending then 'Delivery will be added once the delivery company confirms the cost.' end), '');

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

notify pgrst, 'reload schema';
