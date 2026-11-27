-- ============================================================
-- 85. The order confirmation, in the farm's own look.
--
-- The email a customer gets when their order comes in was a plain
-- letter: no logo, a bulleted list, a grey line and the farm's name.
-- The email to the mailing list (83) has had the logo, a heading and a
-- dark footer since it began, and the two did not look as if they came
-- from the same place.
--
-- mail_card() is that look as a frame anything can be put in: the logo
-- (farm_business.mail_logo_url, or the farm's name where there is
-- none), a heading and a line under it, the words, and a footer with
-- the farm's name, phone, email and website. No street address — as
-- on the website, that goes on an invoice and nowhere else — and no
-- unsubscribe link, because this is not sent to a list.
--
-- queue_order_mail() is 84's, replaced whole. Only the customer's HTML
-- changes: the lines of the order as rows, what happens next as
-- numbered steps, "Delivering to" and "Your note" as panels. The words
-- are the ones it had, and the text part of the email is untouched, so
-- it still says what the website's thank-you page says. The notice to
-- the farm keeps its plain frame: it is a working note, not a letter.
-- ============================================================

-- p_lead is HTML already (the caller escapes what it puts in it, so a
-- reference can be bold); p_preview and p_head are text. p_inner is the
-- email's own HTML.
create or replace function mail_card(p_farm uuid, p_preview text, p_head text, p_lead text, p_inner text)
returns text
language plpgsql stable security definer set search_path = public as $$
declare
  sans    constant text := '-apple-system,''Segoe UI'',Helvetica,Arial,sans-serif';
  serif   constant text := 'Georgia,''Times New Roman'',serif';
  f       farm%rowtype;
  b       farm_business%rowtype;
  v_site  text;
  v_logo  text;
  v_tel   text;
  v_head  text := nullif(btrim(coalesce(p_head, '')), '');
  v_lead  text := nullif(btrim(coalesce(p_lead, '')), '');
begin
  select * into f from farm where id = p_farm;
  select * into b from farm_business where farm_id = p_farm;
  v_site := 'https://' || nullif(btrim(regexp_replace(lower(b.website), '^https?://', ''), ' /'), '');
  v_logo := case when b.mail_logo_url ~ '^https://[^\s<>"]+$' then b.mail_logo_url end;
  v_tel  := nullif(regexp_replace(coalesce(b.phone, ''), '[^0-9+]', '', 'g'), '');

  return coalesce('<div style="display:none;max-height:0;overflow:hidden;mso-hide:all;font-size:1px;line-height:1px;color:#ffffff">'
                  || html_esc(nullif(btrim(coalesce(p_preview, '')), '')) || '</div>', '')
    || '<table role="presentation" align="center" width="600" cellpadding="0" cellspacing="0" '
    || 'style="width:100%;max-width:600px;margin:0 auto;border-collapse:collapse;border:1px solid #dfe4dc;background:#ffffff">'

    -- who it is from
    || '<tr><td align="center" style="padding:26px 24px 14px;font-family:' || serif || ';font-size:22px;font-weight:bold;color:#16211b">'
    || coalesce('<a href="' || html_esc(v_site) || '/" style="text-decoration:none;color:#16211b">', '')
    || coalesce('<img src="' || html_esc(v_logo) || '" width="132" alt="' || html_esc(f.name)
                || '" style="display:block;border:0;width:132px;height:auto;margin:0 auto">', html_esc(f.name), '')
    || case when v_site is not null then '</a>' else '' end
    || '</td></tr>'

    -- the heading and the line under it
    || case when v_head is null and v_lead is null then '' else
         '<tr><td align="center" style="padding:8px 28px 22px;font-family:' || serif || ';color:#16211b">'
         || coalesce('<h1 style="margin:0 0 10px;font-size:30px;line-height:1.2;font-weight:bold;color:#16211b">'
                     || html_esc(v_head) || '</h1>', '')
         || coalesce('<p style="margin:0;font-size:18px;line-height:1.4;color:#16211b">' || v_lead || '</p>', '')
         || '</td></tr>' end

    -- the words
    || '<tr><td style="padding:22px 28px 10px;border-top:1px solid #dfe4dc;font-family:' || sans
    || ';font-size:16px;line-height:1.6;color:#2b352f;overflow-wrap:anywhere;word-break:break-word">'
    || coalesce(p_inner, '')
    || '</td></tr>'

    -- who it is from, again, where a reader looks for it
    || '<tr><td align="center" style="padding:20px 28px 22px;background:#16211b;font-family:' || sans
    || ';font-size:12px;line-height:1.6;color:#aab7af;overflow-wrap:anywhere;word-break:break-word">'
    || '<p style="margin:0;color:#ffffff"><b>' || coalesce(html_esc(f.name), '') || '</b>'
    || coalesce(' &nbsp;&middot;&nbsp; <a href="tel:' || html_esc(v_tel) || '" style="color:#ffffff;text-decoration:none">'
                || html_esc(nullif(btrim(b.phone), '')) || '</a>', '')
    || coalesce(' &nbsp;&middot;&nbsp; <a href="mailto:' || html_esc(nullif(btrim(b.email), ''))
                || '" style="color:#ffffff;text-decoration:none">' || html_esc(nullif(btrim(b.email), '')) || '</a>', '')
    || coalesce(' &nbsp;&middot;&nbsp; <a href="' || html_esc(v_site) || '/" style="color:#ffffff;text-decoration:none">'
                || html_esc(nullif(btrim(b.website), '')) || '</a>', '')
    || '</p></td></tr></table>';
end $$;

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
  it_r    text;      -- and as rows, for the customer's email
  body    text;      -- the customer's email, inside its card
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
  -- The customer's email: a section's heading, a table of rows, a tinted panel.
  h2      constant text := '<p style="margin:26px 0 10px;font-family:Georgia,''Times New Roman'',serif;'
                        || 'font-size:20px;line-height:1.3;font-weight:bold;color:#16211b">';
  tbl     constant text := '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" '
                        || 'style="width:100%;border-collapse:collapse;font-size:16px;line-height:1.5';
  box     constant text := '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" '
                        || 'style="width:100%;border-collapse:collapse;margin:18px 0 0"><tr>'
                        || '<td style="padding:12px 16px;background:#f3f6f1;border-left:4px solid #1d5c33;'
                        || 'font-size:15px;line-height:1.5;color:#2b352f">';
  box_end constant text := '</td></tr></table>';
  dot     constant text := '<span style="display:inline-block;width:24px;height:24px;line-height:24px;'
                        || 'border-radius:12px;background:#1d5c33;color:#ffffff;font-size:13px;'
                        || 'font-weight:bold;text-align:center">';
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
         string_agg('<tr><td style="padding:10px 0;border-top:1px solid #dfe4dc"><b style="color:#16211b">'
                       || l.qty || ' &times; ' || html_esc(l.description) || '</b>'
                       || coalesce('<br><span style="font-size:14px;color:#5b665f">' || html_esc(a.txt)
                                   || '</span>', '') || '</td></tr>',
                    '' order by l.sort, l.created_at),
         coalesce(bool_or(l.for_butcher), false)
    into it_t, it_h, it_r, v_cut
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
    -- The same words as the text above, in the farm's card (mail_card):
    -- what was ordered, what happens next as numbered steps, then where
    -- it is going and the customer's own note, each in a panel.
    body := coalesce(replace(h2, 'margin:26px 0 10px', 'margin:0 0 10px') || 'Your order</p>'
                     || tbl || ';border-bottom:1px solid #dfe4dc">' || it_r || '</table>', '')
      || case when it_r is null then replace(h2, 'margin:26px 0 10px', 'margin:0 0 10px') else h2 end
      || 'What happens next</p>'
      || tbl || '">'
      || (select string_agg('<tr><td width="36" valign="top" style="width:36px;padding:6px 0">'
                            || dot || x.n || '</span></td>'
                            || '<td valign="top" style="padding:6px 0">' || html_esc(x.s) || '</td></tr>',
                            '' order by x.n)
            from unnest(steps) with ordinality as x(s, n)) || '</table>'
      || coalesce(box || '<b style="color:#16211b">Delivering to</b><br>'
                      || replace(html_esc(addr), E'\n', '<br>') || box_end, '')
      || coalesce(box || '<b style="color:#16211b">Your note</b><br>'
                      || replace(html_esc(nullif(o.customer_note, '')), E'\n', '<br>') || box_end, '')
      || '<p style="margin:22px 0 14px">Questions? Reply to this email and mention <b>'
      || html_esc(o.ref) || '</b>.</p>';
    hh := mail_card(o.farm_id,
                    'Your reference is ' || o.ref || '. Here is what happens next.',
                    'Thank you' || coalesce(', ' || nullif(v_first, ''), ''),
                    'We&rsquo;ve got your order. Your reference is <b>' || html_esc(o.ref) || '</b>.',
                    body);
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

-- Like the other parts an email is made of, only the database calls it.
revoke execute on function mail_card(uuid, text, text, text, text) from public, anon, authenticated;
grant execute on function mail_card(uuid, text, text, text, text) to service_role;
