-- ============================================================
-- 86. The invoice email, in the farm's own look.
--
-- The order confirmation has gone out in mail_card() since 85; the
-- invoice that follows it was still the plain letter of 76, so a
-- customer's second email from the farm did not look like the first.
--
-- mail_invoice() is 76's, replaced whole. Only the HTML changes. The
-- card's heading is "Tax Invoice 12" and the line under it is what to
-- pay and by when ("Paid in full" once it is). Then the message typed
-- in Sales, the date, due date and order, who it is to, the lines, the
-- totals, the payment details as a panel, and the note.
--
-- The farm's street address and ABN stay on it, as a tax invoice needs
-- and as the plain one had them: mail_card()'s footer has neither, so
-- they are the last lines of the invoice itself.
--
-- The labels and the figures are the ones it had, in the same order as
-- the page that prints it. The subject and the text part are untouched.
-- ============================================================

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
    || case when i.due_cents > 0
            then ' — ' || money_text(i.due_cents) || ' is due'
                 || coalesce(' by ' || to_char(i.due_on, 'DD/MM/YYYY'), '') || '.'
            else '.' end);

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

  select string_agg(rpad(s.label, 14) || s.val, E'\n' order by s.n),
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
                 (6, 'Total due', 'A' || money_text(i.due_cents), true, true)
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
    || coalesce('Payment details' || E'\n' || nullif(b.payment_details, '') || E'\n\n', '')
    || coalesce(nullif(i.note, '') || E'\n\n', '')
    || '----------------------------------------' || E'\n'
    || mail_sign(i.farm_id, true);

  -- The same invoice as the text above, in the farm's card (mail_card):
  -- the message, when it is dated and what order it is for, who it is
  -- to, the lines and the totals, how to pay as a panel, and whose
  -- invoice it is with the street address and the ABN.
  v_owed := case when i.due_cents > 0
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
                  case when i.due_cents > 0
                       then 'Please pay <b>A' || money_text(i.due_cents) || '</b>' || coalesce(' by ' || day_text(i.due_on), '')
                       when i.paid_cents > 0 then 'Paid in full, with thanks.' end,
                  body);

  return mail_put(i.farm_id, 'invoice', i.order_id, i.id,
                  coalesce(nullif(btrim(p_to), ''), i.customer_email), i.customer_name, null,
                  coalesce(nullif(btrim(p_subject), ''), 'Invoice ' || i.invoice_no || ' from ' || f.name),
                  t, hh);
end $$;
