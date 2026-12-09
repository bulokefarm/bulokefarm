/* Buloke Farm — the public site’s one script. No build step, no libraries.
 *
 * Every page loads config.js then this. It does four things:
 *
 *   1. Paints the header and footer, so there is one copy of each.
 *   2. Keeps the order (the "cart") in localStorage under bf.cart as
 *      [{option_id, qty, answers}] — ids, quantities, and the choice made
 *      for anything the product asks (beef asks about soup bones). Names
 *      and prices are always read fresh from the shop, and the server
 *      ignores any price a browser sends anyway. Customers choose from what
 *      is offered; there is deliberately no free-text request anywhere.
 *   3. Talks to the shop: five functions, and nothing else on the network.
 *        shop_front         what is for sale and when the next harvest is
 *        delivery_lookup    whether the carrier goes to a postcode, and when
 *        delivery_quote     what delivering this order there costs
 *        place_order        writes the order, returns its reference
 *        register_interest  takes an email address for a pack that cannot
 *                           be ordered today, onto the mailing list
 *      and, when place_order says it queued emails, wakes send-mail.
 *
 *      A pack cut from a harvest can be ordered only while a harvest of
 *      its kind is open with room for it (canOrder below; place_order
 *      refuses anything else). Until then the pack and its prices stay on
 *      the page, and an email address is asked for in place of the button.
 *   4. Renders whichever page it is on: the shop home (body data-page="home"),
 *      a product (body data-product="beef"), the order form
 *      (body data-page="order"), or the page the Unsubscribe link in an
 *      email opens (body data-page="unsubscribe", which calls a fourth
 *      function, unsubscribe). Every other page is plain HTML.
 *
 * Two rules that are easy to break:
 *   - Everything from the API goes through esc() before it reaches innerHTML.
 *   - A YYYY-MM-DD from the API is a calendar date, not an instant. It is
 *     parsed as local midnight and never passed through toISOString(), which
 *     would move it a day for anyone east of Greenwich.
 */
(function () {
  "use strict";

  const SHOP = window.SHOP || {};
  const EMAIL = "bulokefarm@gmail.com";
  const UNREACHABLE = "Couldn’t reach us — please email " + EMAIL;
  const BUTCHER = "Cherry Tree Organics, Shop 1, 22-24 Old Princes Highway, Beaconsfield";
  const MAX_QTY = 20;
  const MAX_LINES = 20;

  /* ---------------------------------------------------------- helpers */

  const $ = (sel, root) => (root || document).querySelector(sel);
  const $$ = (sel, root) => Array.from((root || document).querySelectorAll(sel));

  function esc(v) {
    return String(v == null ? "" : v).replace(/[&<>"']/g, (c) =>
      ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
  }

  // 32400 -> "$324", 1550 -> "$15.50", 124800 -> "$1,248"
  function money(cents) {
    const c = Math.max(0, Math.round(Number(cents) || 0));
    const dollars = String(Math.floor(c / 100)).replace(/\B(?=(\d{3})+(?!\d))/g, ",");
    const rest = c % 100;
    return "$" + dollars + (rest ? "." + (rest < 10 ? "0" : "") + rest : "");
  }

  const kg = (n) => (Math.round(Number(n) * 10) / 10) + " kg";

  const DAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
  const MONS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  const MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August",
                  "September", "October", "November", "December"];

  function toDate(d) {
    if (!/^\d{4}-\d{2}-\d{2}/.test(d || "")) return null;
    const t = new Date(String(d).slice(0, 10) + "T00:00:00");
    return isNaN(t.getTime()) ? null : t;
  }
  // "Fri 18 Dec 2026"
  function fmtDate(d) {
    const t = toDate(d);
    return t ? DAYS[t.getDay()] + " " + t.getDate() + " " + MONS[t.getMonth()] + " " + t.getFullYear() : "";
  }
  // "December 2026"
  function fmtMonth(d) {
    const t = toDate(d);
    return t ? MONTHS[t.getMonth()] + " " + t.getFullYear() : "";
  }

  // ["Tue","Fri"] -> "Tue and Fri"; three or more get commas
  function listAnd(a) {
    if (a.length < 2) return a.join("");
    return a.slice(0, -1).join(", ") + " and " + a[a.length - 1];
  }

  const clampQty = (q) => Math.min(MAX_QTY, Math.max(1, parseInt(q, 10) || 1));

  const mailto = (addr) => '<a href="mailto:' + esc(addr) + '">' + esc(addr) + "</a>";

  function unavailableHtml() {
    return '<div class="unavailable"><strong>Ordering is unavailable right now.</strong>' +
      "Please try again shortly, or email " + mailto(EMAIL) + " and we’ll look after you.</div>";
  }

  /* ---------------------------------------------------------- the shop */

  // POST one of the shop’s functions. Resolves with the JSON; rejects with
  // an Error whose message can be shown to a customer as it stands: the
  // server’s own words for a 400, ours for anything else.
  function rpc(fn, body) {
    const ctl = typeof AbortController === "function" ? new AbortController() : null;
    const timer = setTimeout(() => { if (ctl) ctl.abort(); }, 15000);
    return fetch(SHOP.url + "/rest/v1/rpc/" + fn, {
      method: "POST",
      headers: {
        "apikey": SHOP.key,
        "Authorization": "Bearer " + SHOP.key,
        "Content-Type": "application/json"
      },
      body: JSON.stringify(body),
      signal: ctl ? ctl.signal : undefined
    })
      .then((res) => res.text().then((txt) => ({ res: res, txt: txt })))
      .then((r) => {
        clearTimeout(timer);
        let data = null;
        try { data = r.txt ? JSON.parse(r.txt) : null; } catch (e) { data = undefined; }
        if (r.res.ok && data !== undefined) return data;
        const said = r.res.status === 400 && data && typeof data.message === "string" && data.message;
        throw new Error(said || UNREACHABLE);
      }, () => {
        clearTimeout(timer);
        throw new Error(UNREACHABLE);
      });
  }

  // An order's emails are written by the database as part of place_order
  // and wait in a queue; this wakes the function that sends them. It
  // carries nothing and nothing depends on it: if it never arrives, the
  // order is still in, and the queue is sent the next time anyone asks.
  function wakeSender() {
    try {
      fetch(SHOP.url + "/functions/v1/send-mail", {
        method: "POST",
        headers: {
          "apikey": SHOP.key,
          "Authorization": "Bearer " + SHOP.key,
          "Content-Type": "application/json"
        },
        body: "{}",
        keepalive: true
      }).catch(() => {});
    } catch (e) { /* the order is in; the email can wait */ }
  }

  // One shop_front call per page view, shared by whoever asks.
  let shopPromise = null;
  function loadShop() {
    if (!shopPromise) {
      shopPromise = rpc("shop_front", { p_farm: SHOP.farm }).then((d) => {
        if (!d || !Array.isArray(d.products)) throw new Error(UNREACHABLE);
        d.harvests = Array.isArray(d.harvests) ? d.harvests : [];
        d.farm = d.farm || {};
        // The farm's delivery prices (deliveryRates below). An older shop sends none.
        d.delivery = d.delivery && typeof d.delivery === "object" ? d.delivery : null;
        d.products.forEach((p) => {
          p.options = Array.isArray(p.options) ? p.options : [];
          // What the product asks the customer: [{label, choices}], first choice standard.
          // An older shop sends none.
          p.questions = (Array.isArray(p.questions) ? p.questions : [])
            .filter((q) => q && typeof q.label === "string" && q.label && Array.isArray(q.choices) && q.choices.length)
            .map((q) => ({ label: q.label, choices: q.choices.map(String) }));
        });
        return d;
      });
    }
    return shopPromise;
  }

  // option id -> { p: its product, o: the option }
  function optionIndex(shop) {
    const m = {};
    shop.products.forEach((p) => p.options.forEach((o) => { m[o.id] = { p: p, o: o }; }));
    return m;
  }

  // Meat packs are priced by packed weight, so the figure is an estimate.
  const isEstimate = (p) => !!p.from_harvest;
  const priceText = (p, cents) => (isEstimate(p) ? "about " : "") + money(cents);

  // "Small · 12 kg" — or, for something not sold by weight, its label.
  function optionName(o) {
    const bits = [o.label || o.name];
    if (o.size_kg != null) bits.push(kg(o.size_kg));
    return bits.join(" · ");
  }
  // "Small · 12 kg · about $324"; `full` spells out a weightless option’s whole name.
  function optionLine(p, o, full) {
    const name = o.size_kg == null && full ? o.name : optionName(o);
    return name + " · " + priceText(p, o.price_cents);
  }

  // "from about $324", or just the price when every size costs the same.
  function fromPrice(p) {
    const prices = p.options.map((o) => o.price_cents);
    if (!prices.length) return "";
    const lo = Math.min.apply(null, prices), hi = Math.max.apply(null, prices);
    return (lo === hi ? "" : "from ") + priceText(p, lo);
  }

  // The shop sends a question's label and choices and nothing more. Where the
  // butcher's notes say what a question means, one line of it goes by the control.
  const QUESTION_HELP = {
    "Soup bones": "A small bag of marrow bones for soup, on top of the pack weight."
  };

  // Only these have a page of their own; anything new in the shop goes to the order form.
  const PRODUCT_PAGES = { beef: 1, lamb: 1, pies: 1 };
  const productHref = (p) => (PRODUCT_PAGES[p.slug] ? "/" + p.slug : "/order");

  /* ---------------------------------------------------------- what is left */

  // A harvest says how many boxes it has to sell and how many are left
  // (boxes, left_boxes), and each pack how many boxes it is (cartons). A
  // lamb harvest also says a lamb is two boxes (per_head), so it can be put
  // the way people think of it: "4½ of 6 lambs". Beef is put in kilos.
  // None of it is known until the farm has entered the harvest's head or
  // weight; then nothing is said, and nothing is held back.
  const halves = (n) => {
    const w = Math.floor(n);
    return n - w === 0.5 ? (w ? w + "½" : "½") : String(Math.round(n * 100) / 100);
  };
  const knowsLeft = (h) => typeof h.boxes === "number" && typeof h.left_boxes === "number";
  const isFull = (h) => h.status === "closed" || (h.status === "open" && knowsLeft(h) && h.left_boxes <= 0);

  // {text: "4½ of 6 lambs still available", short: "4½ of 6 lambs left", part: 0.75}, or null if unknown.
  function leftOf(h) {
    if (knowsLeft(h) && h.boxes > 0) {
      const part = Math.max(0, Math.min(1, h.left_boxes / h.boxes));
      if (h.per_head) {
        const all = h.boxes / h.per_head, left = h.left_boxes / h.per_head;
        const noun = h.kind === "lamb" ? (all === 1 ? "lamb" : "lambs") : "head";
        return { text: halves(left) + " of " + halves(all) + " " + noun + " still available",
                 short: halves(left) + " of " + halves(all) + " " + noun + " left", part: part };
      }
      if (h.box_kg) {
        return { text: "About " + Math.round(h.left_boxes * h.box_kg) + " kg of " +
          Math.round(h.boxes * h.box_kg) + " kg still available",
                 short: "about " + Math.round(h.left_boxes * h.box_kg) + " kg left", part: part };
      }
      return { text: h.left_boxes + " of " + h.boxes + " boxes still available",
               short: h.left_boxes + " of " + h.boxes + " boxes left", part: part };
    }
    if (typeof h.left_kg === "number" && h.left_kg < 60) {
      const few = "bout " + Math.max(0, Math.round(h.left_kg)) + " kg left";
      return { text: "A" + few, short: "a" + few, part: null };
    }
    return null;
  }

  // The harvest an order for this kind would go on: the first one taking
  // orders that is not full. The shop sends them in date order.
  const takingOrders = (shop, kind) =>
    shop.harvests.find((h) => h.kind === kind && h.status === "open" && !isFull(h)) || null;

  // The most boxes an order of this kind could still be: what the roomiest
  // open harvest has left, and no limit while a harvest's balance is not
  // known. Nought means there is no harvest to put an order on.
  function roomLeft(shop, kind) {
    return shop.harvests.reduce((most, h) =>
      (h.kind !== kind || h.status !== "open" ? most
        : Math.max(most, knowsLeft(h) ? h.left_boxes : Infinity)), 0);
  }
  const boxesOf = (o) => Math.max(1, Number(o.cartons) || 1);

  // A pack cut from a harvest can be ordered only while one is open with
  // room. place_order() has the same rule and refuses anything else, so
  // this is what the page offers, not what keeps an order out. Anything
  // not cut from a harvest (pies) is not waiting on one.
  const canOrder = (shop, p) => !p.from_harvest || roomLeft(shop, p.kind) > 0;
  const fitsNow = (shop, p, o) => !p.from_harvest || boxesOf(o) <= roomLeft(shop, p.kind);

  // ["beef","lamb"] -> "beef or lamb"
  const listOr = (a) => (a.length < 2 ? a.join("") : a.slice(0, -1).join(", ") + " or " + a[a.length - 1]);

  /* ---------------------------------------------------------- tell me when */

  // In place of the button, for packs that cannot be ordered today: an
  // email address. register_interest() puts it on the mailing list with
  // the kinds asked about, and the farm writes to the list when a harvest
  // opens. One listener (below) serves every such form on a page.
  function closedHtml(products) {
    const names = [], kinds = [];
    products.forEach((p) => {
      const n = p.name.toLowerCase();
      if (names.indexOf(n) < 0) names.push(n);
      if (kinds.indexOf(p.kind) < 0) kinds.push(p.kind);
    });
    return '<div class="closed">' +
      "<p><strong>We’re not taking " + esc(listOr(names)) + " orders right now.</strong> " +
        "Leave your email and we’ll let you know as soon as we are.</p>" +
      '<form class="interest" novalidate data-kinds="' + esc(kinds.join(" ")) + '">' +
        '<div class="interest-row">' +
          '<input type="email" name="email" autocomplete="email" inputmode="email" required maxlength="200" ' +
            'placeholder="Your email address" aria-label="Your email address">' +
          '<button class="btn" type="submit">Tell me when</button>' +
        "</div>" +
        // Not for people. A script that fills this in is thanked and ignored.
        '<div class="hp" aria-hidden="true"><label>Website ' +
          '<input type="text" name="website" tabindex="-1" autocomplete="off"></label></div>' +
        '<p class="interest-status" role="status"></p>' +
        '<p class="fine">This adds you to our mailing list: we write when a harvest opens for orders, ' +
          "and every email has an unsubscribe link.</p>" +
      "</form></div>";
  }

  document.addEventListener("submit", (ev) => {
    const form = ev.target && ev.target.closest ? ev.target.closest("form.interest") : null;
    if (!form) return;
    ev.preventDefault();
    const input = form.elements.email, btn = $("button", form), status = $(".interest-status", form);
    if (btn.disabled) return;
    const email = input.value.trim();
    const fail = (html) => { status.className = "interest-status is-error"; status.innerHTML = html; };
    if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) {
      fail("That email address doesn’t look right.");
      input.focus();
      return;
    }
    btn.disabled = true;
    status.className = "interest-status";
    status.textContent = "One moment…";
    rpc("register_interest", { p_farm: SHOP.farm, p: {
      email: email,
      kinds: (form.dataset.kinds || "").split(" ").filter(Boolean),
      website: form.elements.website.value
    } }).then(() => {
      form.classList.add("is-done");
      status.innerHTML = "<strong>Thanks, you’re on the list.</strong> We’ll email " + esc(email) +
        " as soon as we’re taking orders.";
    }, (e) => {
      btn.disabled = false;
      // The message as it came, with our address made tappable if it is in there.
      fail(esc(e && e.message ? e.message : UNREACHABLE).split(esc(EMAIL)).join(mailto(EMAIL)));
    });
  });

  /* ---------------------------------------------------------- harvest dates */

  function harvestItem(h) {
    const month = fmtMonth(h.pickup_on || h.harvest_on);
    if (h.status === "planned") {
      return '<li class="harvest"><span class="tag">Planned</span><p>' +
        esc(month ? month + ", dates to be confirmed" : "Dates to be confirmed") + "</p></li>";
    }
    if (isFull(h)) {
      return '<li class="harvest"><span class="tag tag-closed">Fully booked</span>' +
        (month ? "<p>" + esc(month) + "</p>" : "") + "</li>";
    }

    const rows = [];
    if (h.pickup_on) rows.push(["Local pick-up", fmtDate(h.pickup_on), ""]);
    // Deliveries go out with the carrier from that day on, by its run for
    // each area, so these two are "from" dates and pick-up is a day.
    if (h.delivery_on) rows.push(["Delivery", "from " + fmtDate(h.delivery_on), "the day depends on your area"]);
    if (h.interstate_on || h.interstate_note) {
      rows.push(["Interstate deliveries", h.interstate_on ? "from " + fmtDate(h.interstate_on) : "",
                 h.interstate_note || ""]);
    }
    let html = '<li class="harvest"><span class="tag tag-open">Taking orders now</span>';
    const left = leftOf(h);
    if (left) {
      html += '<div class="avail"><p class="avail-text">' + esc(left.text) + "</p>" +
        (left.part == null ? "" : '<div class="meter" aria-hidden="true"><span style="width:' +
          Math.round(left.part * 100) + '%"></span></div>') + "</div>";
    }
    if (rows.length) {
      html += '<dl class="dates">' + rows.map((r) =>
        "<dt>" + esc(r[0]) + "</dt><dd>" + esc(r[1]) +
        (r[2] ? " <small>" + esc(r[1] ? "(" + r[2] + ")" : r[2]) + "</small>" : "") + "</dd>").join("") + "</dl>";
    } else {
      html += "<p>Dates to be confirmed.</p>";
    }
    if (h.pickup_place) {
      html += '<p class="fine">Pick-up from ' + esc(h.pickup_place) +
        (h.pickup_hours ? " (" + esc(h.pickup_hours) + ")" : "") + "</p>";
    }
    return html + "</li>";
  }

  function harvestBlock(shop, kind) {
    const mine = shop.harvests.filter((h) => h.kind === kind);
    if (!mine.length) {
      return '<p class="muted">Next harvest dates to be confirmed.</p>';
    }
    return '<ul class="harvest-list">' + mine.map(harvestItem).join("") + "</ul>";
  }

  /* ---------------------------------------------------------- the order, kept in the browser */

  // Lines are {option_id, qty, answers}. `answers` is what the customer chose
  // for the product's questions ({"Soup bones": "None"}); a cart saved before
  // there were questions has none, and that reads as the standard choices.

  const CART_KEY = "bf.cart";
  let memCart = null;          // stands in when localStorage is unavailable
  let onCartChange = null;     // the order page listens

  // The answers a product actually asks for: each question, in its order,
  // with the customer's choice if it is still on offer and otherwise the
  // first (standard) one. Anything the product no longer asks is dropped.
  function answersFor(p, given) {
    const out = {};
    p.questions.forEach((q) => {
      const a = given ? given[q.label] : undefined;
      out[q.label] = q.choices.indexOf(a) >= 0 ? a : q.choices[0];
    });
    return out;
  }

  // "Soup bones: None", for a line of text
  const answersText = (answers) => Object.keys(answers).map((k) => k + ": " + answers[k]).join(", ");

  // Two packs of the same size are one line only if they were answered alike.
  function lineKey(it) {
    const a = it.answers || {};
    return it.option_id + "|" + JSON.stringify(Object.keys(a).sort().map((k) => [k, a[k]]));
  }

  // Add a line, or its quantity to the line it matches.
  function mergeLine(cart, line) {
    const same = cart.find((x) => lineKey(x) === lineKey(line));
    if (same) same.qty = clampQty(same.qty + line.qty);
    else if (cart.length < MAX_LINES) cart.push(line);
  }

  function readCart() {
    let raw = memCart;
    if (!raw) {
      try { raw = JSON.parse(localStorage.getItem(CART_KEY) || "[]"); } catch (e) { raw = []; }
    }
    const out = [];
    if (!Array.isArray(raw)) return out;
    raw.forEach((it) => {
      if (!it || typeof it.option_id !== "string" || !it.option_id) return;
      const answers = {};
      if (it.answers && typeof it.answers === "object" && !Array.isArray(it.answers)) {
        Object.keys(it.answers).forEach((k) => { if (typeof it.answers[k] === "string") answers[k] = it.answers[k]; });
      }
      mergeLine(out, { option_id: it.option_id, qty: clampQty(it.qty), answers: answers });
    });
    return out;
  }

  function writeCart(items) {
    try {
      localStorage.setItem(CART_KEY, JSON.stringify(items));
      memCart = null;
    } catch (e) {
      memCart = items;
    }
    paintCartCount();
  }

  // Bring every line whose product we know into step with what that product
  // asks today, and fold together lines that have become the same.
  function tidyCart(index) {
    const before = readCart(), after = [];
    before.forEach((it) => {
      const hit = index[it.option_id];
      mergeLine(after, hit ? { option_id: it.option_id, qty: it.qty, answers: answersFor(hit.p, it.answers) } : it);
    });
    if (JSON.stringify(after) !== JSON.stringify(before)) writeCart(after);
    return after;
  }

  function addToCart(optionId, qty, answers) {
    const cart = readCart();
    mergeLine(cart, { option_id: optionId, qty: clampQty(qty), answers: answers || {} });
    writeCart(cart);
  }

  function paintCartCount() {
    const n = readCart().reduce((sum, it) => sum + it.qty, 0);
    $$(".cart-count").forEach((el) => {
      el.hidden = n === 0;
      el.textContent = String(n);
      const link = el.closest("a");
      if (!link) return;
      if (n) link.setAttribute("aria-label", "Order Now, " + n + " in your order");
      else link.removeAttribute("aria-label");
    });
  }

  window.addEventListener("storage", (ev) => {
    if (ev.key !== CART_KEY && ev.key !== null) return;
    paintCartCount();
    if (onCartChange) onCartChange();
  });

  /* ---------------------------------------------------------- header and footer */

  const NAV = [
    ["/", "Beef &amp; Lamb Orders"],      // the shop: the landing page
    ["/buloke-farm", "Buloke Farm"],
    ["/aboutus", "About Us"],
    ["/why-buloke-meat", "Why Buloke Meat"],
    ["/our-difference", "Our Difference"],
    ["/how-to-cook-it", "How To Cook It"],
    ["/recipes", "Recipes"]
    // Dog Walking is off the site for now: the page is in hidden/ at the top of the repo.
  ];
  // A page under one of the menu's: the pack pages and the order form are the shop.
  const NAV_PARENT = { "/beef-recipes": "/recipes", "/lamb-recipes": "/recipes",
                       "/beef": "/", "/lamb": "/", "/pies": "/", "/order": "/" };

  // "/aboutus.html", "/aboutus/" and "/aboutus" are the same page.
  function herePath() {
    let p = location.pathname.replace(/\/index(\.html)?$/, "/").replace(/\.html$/, "");
    if (p.length > 1) p = p.replace(/\/+$/, "");
    return p || "/";
  }

  function navLinks() {
    const here = herePath();
    return NAV.map((n) => {
      const cur = n[0] === here ? ' aria-current="page"' : (NAV_PARENT[here] === n[0] ? ' class="is-here"' : "");
      return '<li><a href="' + n[0] + '"' + cur + ">" + n[1] + "</a></li>";
    }).join("");
  }

  function paintChrome() {
    const header = $("#site-header");
    if (header) {
      header.innerHTML =
        '<div class="wrap header-inner">' +
          '<a class="brand" href="/" aria-label="Buloke Farm — beef and lamb orders">' +
            '<img src="/img/logo.jpg" alt="" width="591" height="510">' +
            '<span class="brand-name" aria-hidden="true">Buloke Farm</span>' +
          "</a>" +
          '<nav class="site-nav" id="site-nav" aria-label="Main"><ul>' + navLinks() + "</ul></nav>" +
          '<a class="btn btn-order" href="/order">Order Now <span class="cart-count" hidden></span></a>' +
          '<button class="nav-toggle" type="button" aria-expanded="false" aria-controls="site-nav" aria-label="Menu">' +
            '<svg class="bars" width="22" height="22" viewBox="0 0 22 22" aria-hidden="true"><path d="M3 6h16M3 11h16M3 16h16" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/></svg>' +
            '<svg class="x" width="22" height="22" viewBox="0 0 22 22" aria-hidden="true"><path d="M5 5l12 12M17 5L5 17" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/></svg>' +
          "</button>" +
        "</div>";
      header.insertAdjacentHTML("beforebegin", '<a class="skip-link" href="#main">Skip to content</a>');

      const nav = $("#site-nav"), toggle = $(".nav-toggle", header);
      const setOpen = (open) => {
        nav.classList.toggle("is-open", open);
        toggle.setAttribute("aria-expanded", open ? "true" : "false");
      };
      toggle.addEventListener("click", () => setOpen(toggle.getAttribute("aria-expanded") !== "true"));
      nav.addEventListener("click", (ev) => { if (ev.target.closest("a")) setOpen(false); });
      document.addEventListener("keydown", (ev) => {
        if (ev.key === "Escape" && toggle.getAttribute("aria-expanded") === "true") { setOpen(false); toggle.focus(); }
      });
    }

    const footer = $("#site-footer");
    if (footer) {
      footer.innerHTML =
        '<div class="wrap footer-inner">' +
          '<div><img class="footer-logo" src="/img/logo.jpg" alt="Buloke Farm" width="591" height="510" loading="lazy"></div>' +
          "<div><h2>Buloke Farm</h2>" +
            // The region, not the street: the farm's address is on invoices, not advertised here.
            "<address><p>Gippsland, Victoria</p>" +
            "<p>" + mailto(EMAIL) + "</p></address>" +
            "<p>ABN 21 620 822 033</p></div>" +
          "<div><h2>Explore</h2><ul>" +
            NAV.map((n) => '<li><a href="' + n[0] + '">' + n[1] + "</a></li>").join("") + "</ul></div>" +
          "<div><h2>Follow</h2><ul>" +
            '<li><a href="https://www.instagram.com/bulokefarm/" rel="noopener">Instagram</a></li>' +
            '<li><a href="https://www.facebook.com/bulokefarm" rel="noopener">Facebook</a></li>' +
          "</ul></div>" +
        "</div>";
    }
    paintCartCount();
  }

  /* ---------------------------------------------------------- shop home */

  function tileHtml(shop, p) {
    const open = canOrder(shop, p);
    const extra = !open ? "Not taking orders right now"
      : p.deposit_cents > 0 ? money(p.deposit_cents) + " deposit per pack"
      : (p.local_only ? "Pick-up / local only" : "");
    return '<a class="tile" href="' + esc(productHref(p)) + '">' +
      '<div class="tile-photo">' + (p.image_url
        ? '<img src="' + esc(p.image_url) + '" alt="" loading="lazy" width="800" height="600">' : "") + "</div>" +
      '<div class="tile-body">' +
        "<h3>" + esc(p.name) + "</h3>" +
        (p.summary ? '<span class="tile-summary">' + esc(p.summary) + "</span>" : "") +
        '<span class="tile-price">' + esc(fromPrice(p)) + (extra ? "<small>" + esc(extra) + "</small>" : "") + "</span>" +
        '<span class="tile-cta">' + (!open ? "See the packs" : p.options.length > 1 ? "Choose yours" : "Order") + " &rarr;</span>" +
      "</div></a>";
  }

  function initHome() {
    const tiles = $("#shop-products"), dates = $("#shop-harvests");
    loadShop().then((shop) => {
      paintDeliveryRates(shop);
      const selling = shop.products.filter((p) => p.options.length);
      const cut = selling.filter((p) => p.from_harvest);
      if (tiles) tiles.innerHTML = selling.length ? selling.map((p) => tileHtml(shop, p)).join("") : unavailableHtml();
      if (dates) {
        // A kind with no harvest to order from says so, and asks for an email address.
        dates.innerHTML = cut.length ? cut.map((p) => {
          const open = canOrder(shop, p), name = esc(p.name.toLowerCase());
          return '<div class="card"><h3>' + esc(p.name) + " packs</h3>" + harvestBlock(shop, p.kind) +
            (open ? "" : closedHtml([p])) +
            '<p class="card-cta"><a class="btn btn-ghost" href="' + productHref(p) + '">' +
              (open ? "Choose your " + name + " pack" : "See the " + name + " packs") + " &rarr;</a></p></div>";
        }).join("")
          : '<p class="muted">Next harvest dates to be confirmed.</p>';
      }
      // One line in the picture at the top: what can be ordered today, and how
      // much of it is left. Or, with nothing to order, that and where to ask.
      const now = $("#hero-now");
      if (now) {
        const bits = cut.map((p) => {
          const h = takingOrders(shop, p.kind), left = h && leftOf(h);
          return h ? p.name + (left ? " — " + left.short : "") : "";
        }).filter(Boolean);
        if (bits.length) {
          now.innerHTML = "<strong>Taking orders now:</strong> " + bits.map(esc).join(" · ");
          now.hidden = false;
        } else if (cut.length) {
          now.innerHTML = "<strong>We’re not taking " + esc(listOr(cut.map((p) => p.name.toLowerCase()))) +
            " orders right now.</strong> Leave your email below and we’ll tell you when the next harvest opens.";
          now.hidden = false;
        }
      }
    }).catch(() => {
      if (tiles) tiles.innerHTML = unavailableHtml();
      if (dates) dates.innerHTML = '<p class="muted">Harvest dates aren’t available right now. Email ' +
        mailto(EMAIL) + " and we’ll let you know.</p>";
    });
  }

  /* ---------------------------------------------------------- product page */

  // The shop’s description is plain text: a blank line starts a paragraph,
  // a single newline is a line break, and a short line in capitals
  // ("WHOLE LAMB") is a sub-heading.
  function descriptionHtml(text) {
    const isHeading = (line) => line.length >= 3 && line.length <= 48 &&
      /[A-Z]{2}/.test(line) && !/[a-z]/.test(line);
    let html = "";
    String(text || "").replace(/\r\n?/g, "\n").split(/\n\s*\n/).forEach((block) => {
      let para = [];
      const flush = () => { if (para.length) { html += "<p>" + para.join("<br>") + "</p>"; para = []; } };
      block.split("\n").forEach((raw) => {
        const line = raw.trim();
        if (!line) return;
        if (isHeading(line)) { flush(); html += "<h3>" + esc(line) + "</h3>"; }
        else para.push(esc(line));
      });
      flush();
    });
    return html;
  }

  // Thumbnails are plain links to the photo, so they work with no script;
  // with it, a click swaps the big picture instead.
  function initGallery() {
    const g = $("[data-gallery]");
    if (!g) return;
    const main = $(".gallery-stage img", g);
    g.addEventListener("click", (ev) => {
      const a = ev.target.closest(".gallery-thumbs a");
      if (!a || !main) return;
      ev.preventDefault();
      const img = $("img", a);
      main.src = a.getAttribute("href");
      if (img) {
        main.alt = img.alt;
        main.setAttribute("width", img.getAttribute("width"));
        main.setAttribute("height", img.getAttribute("height"));
      }
      $$(".gallery-thumbs a", g).forEach((t) => t.removeAttribute("aria-current"));
      a.setAttribute("aria-current", "true");
    });
  }

  function qtyHtml(id, value, label, attrs) {
    return '<div class="qty">' +
      '<button type="button" data-step="-1" aria-label="One fewer"' + (value <= 1 ? " disabled" : "") + ">&minus;</button>" +
      '<input type="number" inputmode="numeric" min="1" max="' + MAX_QTY + '" step="1" value="' + value + '"' +
        (id ? ' id="' + id + '"' : "") + ' aria-label="' + esc(label) + '"' + (attrs || "") + ">" +
      '<button type="button" data-step="1" aria-label="One more"' + (value >= MAX_QTY ? " disabled" : "") + ">+</button>" +
      "</div>";
  }

  function initProduct(slug) {
    initGallery();
    const buy = $("#product-buy"), sum = $("#product-summary"),
          desc = $("#product-desc"), harvest = $("#product-harvest");
    if (!buy) return;

    loadShop().then((shop) => {
      const p = shop.products.find((x) => x.slug === slug);
      if (!p || !p.options.length) {
        buy.innerHTML = '<div class="unavailable"><strong>Not available at the moment.</strong>' +
          'See <a href="/">what we’re taking orders for</a>, or email ' + mailto(EMAIL) + ".</div>";
        return;
      }
      const weighed = p.options.some((o) => o.size_kg != null);
      const ordering = canOrder(shop, p);
      // How many of each pack the harvest now taking orders still has room
      // for. A pack too big for it goes on a later open harvest if one has
      // the room, and otherwise cannot be chosen.
      const open = p.from_harvest ? takingOrders(shop, p.kind) : null;
      const fits = (o) => fitsNow(shop, p, o);
      const leftNote = (o) => {
        if (!open || !knowsLeft(open)) return "";
        const n = Math.floor(open.left_boxes / boxesOf(o));
        return n > 0 ? '<span class="choice-left">' + n + " left on this harvest</span>"
          : '<span class="choice-left is-none">Not enough left on this harvest' +
            (fits(o) ? " — we’ll put it on the next" : "") + "</span>";
      };
      const optionText = (o) =>
        '<span class="choice-text"><span class="choice-title">' + esc(optionName(o)) + "</span>" +
        (o.size_kg == null && o.label && o.name !== o.label ? '<span class="choice-sub">' + esc(o.name) + "</span>" : "") +
        (ordering ? leftNote(o) : "") +
        '</span><span class="choice-price">' + esc(priceText(p, o.price_cents)) + "</span>";
      const notes =
        '<div class="note">' +
          (isEstimate(p) ? "<p><strong>Prices are estimates.</strong> The final price is by packed retail weight.</p>" : "") +
          (p.deposit_cents > 0
            ? "<p><strong>" + money(p.deposit_cents) + " deposit per pack</strong> secures your order. No payment now — " +
              "we’ll email an invoice for the deposit with payment details, and the balance is invoiced once your order is packed.</p>"
            : "<p><strong>No deposit, and no payment now.</strong> We’ll email an invoice with payment details.</p>") +
          (p.local_only ? "<p><strong>Pick-up / local only.</strong> Further away? Email " + mailto(EMAIL) + " and we’ll see what we can arrange.</p>" : "") +
        "</div>";

      const title = $("#product-name");
      if (title && p.name) title.textContent = p.name;
      if (sum && p.summary) sum.textContent = p.summary;
      if (desc) desc.innerHTML = descriptionHtml(p.description);
      if (harvest && p.from_harvest) {
        harvest.innerHTML = "<h2>Next harvest</h2>" + harvestBlock(shop, p.kind);
        harvest.hidden = false;
      }

      // No harvest to order from: the sizes and prices to read, and an
      // email address in place of the button.
      if (!ordering) {
        buy.innerHTML =
          '<p class="label">' + (weighed ? "Sizes" : "Choices") + "</p>" +
          '<ul class="choices packs">' + p.options.map((o) =>
            '<li class="choice is-static">' + optionText(o) + "</li>").join("") + "</ul>" +
          closedHtml([p]) + notes;
        return;
      }

      const first = p.options.findIndex(fits);
      buy.innerHTML =
        '<form class="buy" id="buy-form">' +
          "<fieldset><legend>" + (weighed ? "Size" : "Choose") + '</legend><div class="choices">' +
            p.options.map((o, i) =>
              '<label class="choice"><input type="radio" name="option" value="' + esc(o.id) + '"' +
              (i === first ? " checked" : "") + (fits(o) ? "" : " disabled") + ">" +
              optionText(o) + "</label>").join("") +
          "</div></fieldset>" +
          p.questions.map((q, n) =>
            "<fieldset><legend>" + esc(q.label) + '</legend><div class="choices choices-row">' +
              q.choices.map((c, i) =>
                '<label class="choice"><input type="radio" name="ask' + n + '" value="' + esc(c) + '"' + (i === 0 ? " checked" : "") + ">" +
                '<span class="choice-text"><span class="choice-title">' + esc(c) + "</span></span></label>").join("") +
            "</div>" + (QUESTION_HELP[q.label] ? '<p class="fine ask-help">' + esc(QUESTION_HELP[q.label]) + "</p>" : "") +
            "</fieldset>").join("") +
          '<div class="buy-row">' +
            '<div><label class="label" for="buy-qty">Quantity</label>' + qtyHtml("buy-qty", 1, "Quantity") + "</div>" +
            '<button class="btn" type="submit">Add to order</button>' +
          "</div>" +
          '<p class="buy-status" role="status"></p>' +
        "</form>" + notes;

      const form = $("#buy-form"), qty = $("#buy-qty"), status = $(".buy-status", form);
      const paintQty = (n) => {
        qty.value = n;
        $('[data-step="-1"]', form).disabled = n <= 1;
        $('[data-step="1"]', form).disabled = n >= MAX_QTY;
      };
      form.addEventListener("click", (ev) => {
        const b = ev.target.closest("[data-step]");
        if (b) paintQty(clampQty(clampQty(qty.value) + Number(b.dataset.step)));
      });
      qty.addEventListener("change", () => paintQty(clampQty(qty.value)));
      form.addEventListener("submit", (ev) => {
        ev.preventDefault();
        // The radio that is ticked, not the group's value: a pack that does
        // not fit the harvest is disabled, and a lone radio has a value regardless.
        const ticked = $('input[name="option"]:checked:not(:disabled)', form);
        if (!ticked) return;
        const picked = ticked.value;
        const n = clampQty(qty.value);
        const chosen = {};
        p.questions.forEach((q, i) => { chosen[q.label] = form.elements["ask" + i].value; });
        // Lines saved before the product asked anything take its standard
        // answers first, so a like-for-like pack joins its line.
        tidyCart(optionIndex(shop));
        addToCart(picked, n, answersFor(p, chosen));
        paintQty(1);
        status.innerHTML = "Added to your order." + ' <a href="/order">Review and place your order &rarr;</a>';
      });
    }).catch(() => {
      buy.innerHTML = unavailableHtml();
    });
  }

  /* ---------------------------------------------------------- delivery prices */

  // The farm's price list for delivery, GST included, as shop_front has it:
  // a first box and each box after it, for the areas it calls metro (the
  // carrier's zones, by name) and for anywhere else the carrier goes.
  //   "Delivery in Melbourne Metro is $35 for one box, $40 for two and $5 for
  //    each box after that; anywhere else we deliver, it is $40 a box."
  // "" for a shop with no list. The price of one order is the shop's to
  // work out (delivery_quote): this is only the list.
  const MAY_CHANGE = "Delivery prices are subject to change: your invoice confirms the fee.";
  function deliveryRates(shop) {
    const d = shop && shop.delivery;
    if (!d) return "";
    const num = (v) => (v == null || isNaN(Number(v)) ? null : Number(v));
    const tier = (first, extra) => {
      if (first == null) return "";
      if (extra == null || extra === first) return money(first) + " a box";
      if (extra === 0) return money(first) + " however many boxes";
      return money(first) + " for one box, " + money(first + extra) + " for two and " + money(extra) + " for each box after that";
    };
    const zones = (Array.isArray(d.metro_zones) ? d.metro_zones : []).map(String).filter(Boolean);
    const metro = zones.length ? tier(num(d.metro_cents), num(d.metro_extra_cents)) : "";
    const other = tier(num(d.else_cents), num(d.else_extra_cents));
    if (metro && other) return "Delivery in " + listAnd(zones) + " is " + metro + "; anywhere else we deliver, it is " + other + ".";
    if (metro) return "Delivery in " + listAnd(zones) + " is " + metro + ".";
    return other ? "Delivery is " + other + "." : "";
  }
  // Wherever a page says what delivery costs (data-delivery-rates), say the
  // list. With no list the words in the HTML stand.
  function paintDeliveryRates(shop) {
    const said = deliveryRates(shop);
    if (said) $$("[data-delivery-rates]").forEach((el) => { el.textContent = said + " " + MAY_CHANGE; });
  }

  /* ---------------------------------------------------------- order page */

  function initOrder() {
    const root = $("#order-root"), form = $("#order-form"), loading = $("#order-loading");
    if (!root || !form) return;

    const lines = $("#cart-lines"), totals = $("#cart-totals"), addSel = $("#add-option"),
          addBtn = $("#add-btn"), notice = $("#cart-notice"), roomNote = $("#cart-room"),
          closedBox = $("#order-closed"),
          deliveryBox = $("#delivery-fields"), lookup = $("#postcode-lookup"), localNote = $("#local-note"),
          summary = $("#order-summary"), errorBox = $("#order-error"), submit = $("#order-submit");

    let shop = null, index = {}, busy = false, done = false, roomErr = false;

    const fulfilment = () => form.elements.fulfilment.value || "pickup_butcher";
    const cartNow = () => readCart().filter((it) => index[it.option_id]);

    // What delivering this order costs by the farm's price list (migration 98).
    // The shop is asked with what the order would send, so the form says what
    // the order will say. Answers are kept; a slow one for an order that has
    // since changed is dropped; no answer, or none in time, shows no price.
    // quote is the price for the order as it stands, or null.
    const quotes = {};
    let quote = null, quoteKey = "", quoteTimer = 0;
    function askQuote() {
      const cart = cartNow(), pc = form.elements.postcode.value.trim(), suburb = form.elements.suburb.value.trim();
      const items = cart.map((it) => ({ option_id: it.option_id, qty: it.qty }));
      const key = shop && shop.delivery && fulfilment() === "delivery" && /^\d{4}$/.test(pc) && cart.length
        ? JSON.stringify([pc, suburb.toLowerCase(), items]) : "";
      if (key === quoteKey) return;
      quoteKey = key;
      quote = key && quotes[key] || null;
      paintCart(true);
      if (!key || key in quotes) return;
      rpc("delivery_quote", { p_farm: SHOP.farm, p: { postcode: pc, suburb: suburb, items: items } }).then((d) => {
        quotes[key] = d && d.cents != null ? d : null;
        if (key === quoteKey) { quote = quotes[key]; paintCart(true); }
      }, () => { /* no price is shown; the order is priced when it is placed */ });
    }
    // Typing a suburb asks once it stops, not at every letter.
    const quoteSoon = () => { clearTimeout(quoteTimer); quoteTimer = setTimeout(askQuote, 400); };

    // More boxes of a kind than any open harvest has left: place_order would
    // refuse the order, so it is said here first. "" when the order fits.
    function roomProblem() {
      const need = {}, called = {};
      cartNow().forEach((it) => {
        const p = index[it.option_id].p;
        if (!p.from_harvest) return;
        need[p.kind] = (need[p.kind] || 0) + it.qty * boxesOf(index[it.option_id].o);
        called[p.kind] = p.name.toLowerCase();
      });
      const over = Object.keys(need).filter((k) => need[k] > roomLeft(shop, k));
      if (!over.length) return "";
      return over.map((k) => {
        const h = takingOrders(shop, k), left = h && leftOf(h);
        return "There isn’t enough " + called[k] + " left on this harvest for your order" +
          (left ? " (" + left.short + ")" : "") + ".";
      }).join(" ") + " Please take some out to go on.";
    }

    // "12kg Beef Pack" already says its size; "1/2 Lamb Pack" does not.
    function lineSub(p, o) {
      const bits = [];
      const name = o.name.toLowerCase();
      if (o.label && name.indexOf(o.label.toLowerCase()) < 0) bits.push(o.label);
      if (o.size_kg != null && name.replace(/\s/g, "").indexOf(kg(o.size_kg).replace(/\s/g, "")) < 0) bits.push(kg(o.size_kg));
      bits.push(priceText(p, o.price_cents) + " each");
      return bits.join(" · ");
    }

    // quoted: called by askQuote itself, which must not be asked again.
    function paintCart(quoted) {
      const cart = cartNow();
      let total = 0, deposit = 0, est = false;
      lines.innerHTML = cart.length ? cart.map((it) => {
        const p = index[it.option_id].p, o = index[it.option_id].o;
        total += o.price_cents * it.qty;
        deposit += (p.deposit_cents || 0) * it.qty;
        est = est || isEstimate(p);
        const chosen = answersFor(p, it.answers);
        return '<li class="cart-line" data-key="' + esc(lineKey(it)) + '">' +
          '<div><span class="cart-name">' + esc(o.name) + '</span><span class="cart-sub">' + esc(lineSub(p, o)) + "</span></div>" +
          '<div class="cart-amount">' + esc(priceText(p, o.price_cents * it.qty)) + "</div>" +
          (p.questions.length ? '<div class="cart-asks">' + p.questions.map((q) =>
            '<label class="cart-ask"><span>' + esc(q.label) + '</span><select data-ask="' + esc(q.label) + '">' +
              q.choices.map((c) => '<option value="' + esc(c) + '"' + (c === chosen[q.label] ? " selected" : "") + ">" + esc(c) + "</option>").join("") +
            "</select></label>").join("") + "</div>" : "") +
          '<div class="cart-controls">' + qtyHtml("", it.qty, "Quantity of " + o.name) +
            '<button type="button" class="link-btn" data-remove>Remove<span class="sr-only"> ' + esc(o.name) + "</span></button></div>" +
          "</li>";
      }).join("") : '<li class="cart-empty">Nothing in your order yet — choose a pack below to get started.</li>';

      // A delivery with a price (askQuote) is a line of its own, and in the total.
      const del = fulfilment() === "delivery" && quote ? Number(quote.cents) : null;
      const boxes = del != null ? Number(quote.boxes) || 0 : 0;
      totals.innerHTML = cart.length
        ? '<dl class="totals">' +
            (del != null
              ? "<div><dt>Your order</dt><dd>" + (est ? "about " : "") + money(total) + "</dd></div>" +
                "<div><dt>Delivery" + (boxes ? " — " + boxes + (boxes === 1 ? " box" : " boxes") : "") + "</dt><dd>" + money(del) + "</dd></div>"
              : "") +
            '<div class="grand"><dt>' + (est ? "Estimated total" : "Total") + "</dt><dd>" + (est ? "about " : "") + money(total + (del || 0)) + "</dd></div>" +
            (deposit > 0 ? "<div><dt>Deposit to secure your order</dt><dd>" + money(deposit) + "</dd></div>" : "") +
          "</dl>" +
          (est ? '<p class="fine">Pack prices are estimates — the final price is by packed retail weight.</p>' : "") +
          (del != null ? '<p class="fine">Delivery is our standard price, GST included, and is subject to change: your invoice confirms it.</p>' : "")
        : "";

      summary.textContent = !cart.length || deposit > 0
        ? "No payment now. We’ll email an invoice for the deposit" + (cart.length ? " (" + money(deposit) + ")" : "") +
          " with payment details; the balance is invoiced once your order is packed."
        : "No payment now. We’ll email an invoice with payment details.";

      const why = roomProblem();
      if (roomNote) {
        roomNote.textContent = why;
        roomNote.hidden = !why;
      }
      // Said again by the button if they pressed it; gone once the order fits.
      if (roomErr && !why) { roomErr = false; clearError(); }
      paintLocalNote();
      if (!quoted) askQuote();     // the boxes may have changed
    }

    // Pies don’t go by carrier. Say so the moment the two are combined.
    function paintLocalNote() {
      const names = [];
      cartNow().forEach((it) => {
        const p = index[it.option_id].p;
        if (p.local_only && names.indexOf(p.name) < 0) names.push(p.name);
      });
      const show = names.length > 0 && fulfilment() === "delivery";
      localNote.hidden = !show;
      localNote.textContent = show
        ? listAnd(names) + " are pick-up / local only. Place the order and we’ll be in touch about getting them to you."
        : "";
    }

    // A line is found again by its key: which pack, answered how.
    const lineEl = (key) => $$(".cart-line", lines).find((x) => x.dataset.key === key);

    function setQty(key, qty) {
      const cart = readCart();
      const it = cart.find((x) => lineKey(x) === key);
      if (!it) return;
      it.qty = clampQty(qty);
      writeCart(cart);
      paintCart();
    }

    // Change one answer on one line. If that makes it the same as another
    // line, the two become one. Returns the line's key afterwards.
    function setAnswer(key, label, choice) {
      const cart = readCart();
      const it = cart.find((x) => lineKey(x) === key);
      if (!it) return key;
      const given = Object.assign({}, it.answers);
      given[label] = choice;
      it.answers = answersFor(index[it.option_id].p, given);
      const now = lineKey(it);
      const folded = [];
      cart.forEach((l) => mergeLine(folded, l));
      writeCart(folded);
      paintCart();
      return now;
    }

    lines.addEventListener("click", (ev) => {
      const li = ev.target.closest(".cart-line");
      if (!li) return;
      const key = li.dataset.key;
      const step = ev.target.closest("[data-step]");
      if (step) {
        const it = readCart().find((x) => lineKey(x) === key);
        if (!it) return;
        const dir = step.dataset.step;
        setQty(key, it.qty + Number(dir));
        // The list was redrawn; put the keyboard back where it was.
        const again = lineEl(key);
        const btn = again && $('[data-step="' + dir + '"]', again);
        if (btn && !btn.disabled) btn.focus(); else if (again) $("input", again).focus();
      } else if (ev.target.closest("[data-remove]")) {
        writeCart(readCart().filter((x) => lineKey(x) !== key));
        paintCart();
        addSel.focus();
      }
    });
    lines.addEventListener("change", (ev) => {
      const li = ev.target.closest(".cart-line");
      if (!li) return;
      if (ev.target.matches("select[data-ask]")) {
        const label = ev.target.dataset.ask;
        const again = lineEl(setAnswer(li.dataset.key, label, ev.target.value));
        const sel = again && $$("select[data-ask]", again).find((s) => s.dataset.ask === label);
        if (sel) sel.focus();
      } else if (ev.target.matches("input")) {
        setQty(li.dataset.key, ev.target.value);
      }
    });
    // Enter in a quantity box means "that many", not "place the order".
    lines.addEventListener("keydown", (ev) => {
      if (ev.key === "Enter" && ev.target.matches("input")) { ev.preventDefault(); ev.target.blur(); }
    });

    function say(msg) { notice.textContent = msg; notice.hidden = !msg; }

    addBtn.addEventListener("click", () => {
      if (!addSel.value) { addSel.focus(); return; }
      addToCart(addSel.value, 1, answersFor(index[addSel.value].p));
      addSel.value = "";
      say("");
      clearError();
      paintCart();
    });

    function paintDelivery() {
      const on = fulfilment() === "delivery";
      deliveryBox.hidden = !on;
      ["street", "suburb", "state", "postcode"].forEach((n) => { form.elements[n].required = on; });
      paintLocalNote();
      askQuote();
    }
    $$('input[name="fulfilment"]', form).forEach((r) => r.addEventListener("change", paintDelivery));

    // The carrier’s run for a postcode. Answers are kept, and a slow answer
    // for a postcode that has since been changed is dropped.
    const zones = {};
    let asked = 0;
    function paintLookup(pc, z, failed) {
      lookup.className = "lookup " + (failed ? "" : z ? "yes" : "no");
      if (failed) {
        lookup.textContent = "We couldn’t check " + pc + " just now — place the order and we’ll confirm delivery.";
      } else if (z) {
        const days = Array.isArray(z.days) ? z.days : [];
        lookup.textContent = "We deliver to " + pc + (z.zone ? " (" + z.zone + ")" : "") +
          (days.length ? " on " + listAnd(days) : "");
        const state = form.elements.state;
        if (!state.value && z.region && $$("option", state).some((o) => o.value === z.region)) state.value = z.region;
      } else {
        lookup.textContent = "We don’t have a regular run to " + pc +
          " yet — place the order and we’ll get in touch about delivery";
      }
    }
    form.elements.postcode.addEventListener("input", () => {
      const pc = form.elements.postcode.value.trim();
      const mine = ++asked;
      askQuote();
      if (!/^\d{4}$/.test(pc)) { lookup.textContent = ""; lookup.className = "lookup"; return; }
      if (pc in zones) { paintLookup(pc, zones[pc]); return; }
      lookup.className = "lookup";
      lookup.textContent = "Checking " + pc + "…";
      rpc("delivery_lookup", { p_farm: SHOP.farm, p_postcode: pc }).then((z) => {
        zones[pc] = z || null;
        if (mine === asked) paintLookup(pc, zones[pc]);
      }, () => {
        if (mine === asked) paintLookup(pc, null, true);
      });
    });

    form.elements.suburb.addEventListener("input", quoteSoon);
    form.elements.suburb.addEventListener("change", askQuote);

    function showError(msg) {
      // The message as it came, with our address made tappable if it is in there.
      errorBox.innerHTML = esc(msg).split(esc(EMAIL)).join(mailto(EMAIL));
      errorBox.hidden = false;
      errorBox.scrollIntoView({ block: "nearest" });
    }
    function clearError() { errorBox.hidden = true; errorBox.textContent = ""; }

    form.addEventListener("submit", (ev) => {
      ev.preventDefault();
      if (busy || done || !shop) return;
      clearError();

      const cart = cartNow();
      if (!cart.length) { say("Your order is empty — choose a pack first."); addSel.focus(); return; }
      const tooMuch = roomProblem();
      if (tooMuch) { roomErr = true; showError(tooMuch); return; }
      if (!form.checkValidity()) { form.reportValidity(); return; }

      const val = (n) => (form.elements[n].value || "").trim();
      const ful = fulfilment(), delivery = ful === "delivery";
      const p = {
        name: val("name"),
        email: val("email"),
        phone: val("phone"),
        company: val("company"),
        fulfilment: ful,
        street: delivery ? val("street") : "",
        suburb: delivery ? val("suburb") : "",
        state: delivery ? val("state") : "",
        postcode: delivery ? val("postcode") : "",
        instructions: delivery ? val("instructions") : "",
        note: val("note"),
        website: form.elements.website.value,
        // Ids, quantities and choices only. A product that asks nothing sends no answers.
        items: cart.map((it) => {
          const item = { option_id: it.option_id, qty: it.qty };
          const pr = index[it.option_id].p;
          if (pr.questions.length) item.answers = answersFor(pr, it.answers);
          return item;
        })
      };
      const ordered = cart.map((it, i) => ({
        qty: it.qty,
        name: index[it.option_id].o.name,
        answers: p.items[i].answers ? answersText(p.items[i].answers) : "",
        cut: !!index[it.option_id].p.from_harvest
      }));

      busy = true;
      submit.disabled = true;
      submit.textContent = "Placing your order…";
      rpc("place_order", { p_farm: SHOP.farm, p: p }).then((res) => {
        if (!res || !res.ref) throw new Error(UNREACHABLE);
        if (res.emailed) wakeSender();
        done = true;
        onCartChange = null;
        writeCart([]);
        showConfirmation(res, p, ordered);
      }).catch((e) => {
        busy = false;
        submit.disabled = false;
        submit.textContent = "Place order";
        showError(e && e.message ? e.message : UNREACHABLE);
      });
    });

    function whenLine(res, p) {
      const h = res.harvest || null;
      if (p.fulfilment === "delivery") {
        // (98) The fee the order went in with, where the farm has a price for it.
        const fee = res.delivery_cents != null
          ? " Delivery fee: " + money(res.delivery_cents) + " including GST. That is our standard price and is subject to change; your invoice confirms it."
          : " The delivery fee depends on where you are and is confirmed on your invoice.";
        // The carrier's first run to their address once deliveries start (migration 88),
        // as the email says it. A place off the carrier's schedule has none.
        if (res.expected_on) {
          return "Delivery: expected " + fmtDate(res.expected_on) + ". We’ll let you know if the carrier’s schedule changes that." + fee;
        }
        if (h && (h.delivery_on || h.interstate_on)) {
          return (h.delivery_on ? "Delivery: from " + fmtDate(h.delivery_on) + " (the day depends on your area)." : "") +
            (h.interstate_on ? " Interstate deliveries: from " + fmtDate(h.interstate_on) + "." : "") + fee;
        }
        return "We’ll be in touch to confirm your delivery date." + fee;
      }
      if (p.fulfilment === "pickup_farm") {
        return (h && h.pickup_on ? "Local pick-up: " + fmtDate(h.pickup_on) + ". " : "") +
          "We’ll be in touch to arrange where and when to pick up from us.";
      }
      const place = (h && h.pickup_place) || BUTCHER;
      return h && h.pickup_on
        ? "Pick-up: " + fmtDate(h.pickup_on) + ", from " + place + "."
        : "We’ll be in touch to confirm when your order is ready to pick up from " + place + ".";
    }

    function showConfirmation(res, p, ordered) {
      const email = (shop.farm && shop.farm.email) || EMAIL;
      const dep = Number(res.deposit_cents) || 0;
      const steps = [];
      steps.push(dep > 0
        ? "We’ll email an invoice for the deposit (" + money(dep) + ") with payment details. There is nothing to pay online."
        : "We’ll email an invoice with payment details. There is nothing to pay online.");
      if (ordered.some((l) => l.cut)) {
        steps.push("Once your order is butchered and packed we confirm the weights and invoice the balance.");
      }
      steps.push(whenLine(res, p));

      root.innerHTML =
        '<section class="confirm" tabindex="-1" aria-labelledby="confirm-h">' +
          '<p class="eyebrow">Order received</p>' +
          '<h1 id="confirm-h">Thank you — we’ve got your order</h1>' +
          '<p class="confirm-ref"><span>Your reference</span><strong>' + esc(res.ref) + "</strong></p>" +
          "<ul>" + ordered.map((l) => "<li>" + l.qty + " &times; " + esc(l.name) +
            (l.answers ? " — " + esc(l.answers) : "") + "</li>").join("") + "</ul>" +
          "<h2>What happens next</h2>" +
          "<ol>" + steps.map((s) => "<li>" + esc(s) + "</li>").join("") + "</ol>" +
          (res.emailed ? "<p>We’ve emailed a copy of this to " + esc(p.email) + ". If it isn’t there in a few minutes, check your junk folder.</p>" : "") +
          "<p>Questions? Email " + mailto(email) + " and mention " + esc(res.ref) + ".</p>" +
          '<p class="actions"><a class="btn btn-ghost" href="/">Back to the shop</a></p>' +
        "</section>";
      const box = $(".confirm", root);
      window.scrollTo(0, 0);
      box.focus({ preventScroll: true });
    }

    loadShop().then((d) => {
      shop = d;
      index = optionIndex(d);
      paintDeliveryRates(d);

      // Something put in the order last week may since have been withdrawn,
      // or its harvest may have filled or closed: a pack with no harvest to
      // go on cannot be ordered, so it comes out, and that is said.
      const kept = readCart();
      const live = kept.filter((it) => index[it.option_id]);
      const open = live.filter((it) => canOrder(d, index[it.option_id].p));
      if (open.length !== kept.length) {
        const names = [];
        live.forEach((it) => {
          const p = index[it.option_id].p, n = p.name.toLowerCase();
          if (!canOrder(d, p) && names.indexOf(n) < 0) names.push(n);
        });
        writeCart(open);
        say([
          live.length !== kept.length ? "Something in your order is no longer available and has been taken out." : "",
          names.length ? "We’re not taking " + listOr(names) + " orders right now, so we’ve taken " +
            (names.length > 1 ? "them" : "it") + " out of your order." : ""
        ].filter(Boolean).join(" "));
      }
      // And what is left answers the questions its product asks today.
      tidyCart(index);

      // What can be added: a kind with no harvest to go on is listed but
      // cannot be chosen, and neither can a pack too big for what is left.
      const selling = d.products.filter((p) => p.options.length);
      addSel.innerHTML = '<option value="">Choose a pack…</option>' + selling.map((p) => {
        const on = canOrder(d, p);
        return '<optgroup label="' + esc(p.name + (on ? "" : " — not taking orders right now")) + '">' + p.options.map((o) => {
          const ok = on && fitsNow(d, p, o);
          return '<option value="' + esc(o.id) + '"' + (ok ? "" : " disabled") + ">" + esc(optionLine(p, o, true)) +
            (on && !ok ? " — not enough left on this harvest" : "") + "</option>";
        }).join("") + "</optgroup>";
      }).join("");

      // The kinds that cannot be ordered are said above the form, with
      // somewhere to leave an email address. With nothing at all to order
      // there is no form.
      const shut = selling.filter((p) => !canOrder(d, p));
      const anything = selling.some((p) => canOrder(d, p));
      if (closedBox && shut.length) {
        closedBox.innerHTML = closedHtml(shut) +
          (anything ? "" : '<p class="closed-more"><a href="/#shop">See the packs and prices &rarr;</a></p>');
        closedBox.hidden = false;
      }
      // "Choose your packs…" has nothing under it when there is no form.
      const lede = $(".page-head .lede", root);
      if (lede && !anything) lede.hidden = true;

      onCartChange = paintCart;
      paintDelivery();
      paintCart();
      if (loading) loading.hidden = true;
      form.hidden = !anything;
    }).catch(() => {
      form.hidden = true;
      if (loading) { loading.className = ""; loading.innerHTML = unavailableHtml(); }
    });
  }

  /* ---------------------------------------------------------- leaving the mailing list */

  // /unsubscribe?t=<the subscriber's key>&c=<which email>. Opening the page
  // changes nothing: it asks, and only the button tells the shop. The key
  // is taken out of the address bar once read, so it is not left in the
  // history or passed on by a link from here.
  function initUnsubscribe() {
    const q = new URLSearchParams(location.search);
    const token = (q.get("t") || "").trim(), campaign = (q.get("c") || "").trim();
    const head = $("#unsub-h"), lede = $("#unsub-lede"), actions = $("#unsub-actions"), fine = $("#unsub-fine"), btn = $("#unsub-btn");
    if (!head || !lede || !actions || !fine || !btn) return;
    try { history.replaceState(null, "", location.pathname); } catch (e) { /* the page still works */ }

    const byEmail = "email " + mailto(EMAIL) + " with the word unsubscribe and we’ll take you off the list.";
    const say = (h, l, f) => { head.textContent = h; lede.textContent = l; fine.innerHTML = f || ""; };

    if (!token) {
      say("Unsubscribe", "This page is opened from the Unsubscribe link at the foot of one of our emails.",
          "Came here another way? You can " + byEmail);
      return;
    }
    actions.hidden = false;
    btn.addEventListener("click", () => {
      btn.disabled = true;
      fine.textContent = "One moment…";
      rpc("unsubscribe", { p_token: token, p_campaign: campaign || null }).then((r) => {
        actions.hidden = true;
        if (r && r.ok && r.test) {
          say("That link works", "This was the link from a test email, so nobody has been unsubscribed.");
        } else if (r && r.ok) {
          say("You’re unsubscribed", "We won’t email you about harvests again. Thank you for having been on the list.",
              "Didn’t mean to? Just " + byEmail.replace("unsubscribe and we’ll take you off", "subscribe and we’ll put you back on"));
        } else {
          say("We couldn’t find you", "That link didn’t match anyone on the list. It may be from a very old email.",
              "To be sure, " + byEmail);
        }
      }).catch(() => {
        btn.disabled = false;
        fine.innerHTML = "That didn’t go through. Try again in a moment, or " + byEmail;
      });
    });
  }

  /* ---------------------------------------------------------- go */

  function boot() {
    paintChrome();
    const b = document.body;
    if (b.dataset.page === "home") initHome();
    if (b.dataset.product) initProduct(b.dataset.product);
    if (b.dataset.page === "order") initOrder();
    if (b.dataset.page === "unsubscribe") initUnsubscribe();
  }

  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", boot);
  else boot();
})();
