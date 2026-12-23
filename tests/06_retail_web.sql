\set ON_ERROR_STOP 1
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
do $$
declare w bigint; stock bigint; cash bigint; card bigint; cfg bigint; ses bigint; o bigint; je bigint; site bigint; cart bigint; prov bigint; tx bigint;
        ev bigint; tk bigint; so bigint; lst bigint; ml bigint; n int; srv bigint; q1 bigint; resp text; res jsonb; crs bigint; c1 bigint; forum bigint; post bigint;
begin
  select id into w from catalog.variant where product_id = 1; select stock_location_id into stock from inventory.warehouse where code='WH';
  perform inventory.adjust(w, stock, 50);
  update accounting.journal set profit_account_id = 3, loss_account_id = 4 where code = 'CSH';
  insert into pos.payment_method (name, kind, journal_id) values ('Cash','cash',5) returning id into cash;
  insert into pos.payment_method (name, kind, journal_id) values ('Card','bank',3) returning id into card;
  insert into pos.register (name, warehouse_id, payment_method_ids) values ('Shop', (select id from inventory.warehouse where code='WH'), array[cash, card]) returning id into cfg;
  ses := pos.session_open(cfg, 100);
  o := pos.sale_sync(ses, jsonb_build_object('uuid', gen_random_uuid(), 'lines', jsonb_build_array(jsonb_build_object('variant_id', w, 'quantity', 2)),
                                              'payments', jsonb_build_array(jsonb_build_object('payment_method_id', cash, 'amount', 250))));
  perform pg_temp.eq((select state||'/'||gross_total||'/'||paid_amount from pos.sale where id = o), 'paid/242.00/242.00', 'POS ticket paid, change returned');
  perform pg_temp.eq((select on_hand from inventory.available(w)), 48::numeric, 'POS sale leaves stock immediately');
  -- the till: its catalogue and the ticket it is building are priced as the ticket will be
  perform pg_temp.eq(pos.product_set_till(array[1::bigint], true, null), 1, 'a cashier puts a product on the till');
  perform pg_temp.eq((select is_pos_available from catalog.product where id = 1), true, 'the product is available in POS');
  insert into pos.category (name) values ('Bikes') returning id into n;
  perform pos.product_set_till(array[1::bigint], null, array[n::bigint]);
  perform pg_temp.eq((select pos_category_ids from catalog.product where id = 1), array[n::bigint], 'and files it under a POS category');
  res := pos.till_catalog(cfg);
  perform pg_temp.eq((select (i ->> 'price')::numeric from jsonb_array_elements(res -> 'items') i where (i ->> 'variant_id')::bigint = w), 121.00, 'till catalogue: the price taxes included');
  res := pos.price_preview(cfg, jsonb_build_array(jsonb_build_object('variant_id', w, 'quantity', 2), jsonb_build_object('variant_id', w, 'quantity', 1, 'discount', 50)));
  perform pg_temp.eq((res ->> 'gross')::numeric, 302.50, 'price preview: 2 at 121 and one at half price');
  perform pg_temp.eq((res ->> 'tax')::numeric, 52.50, 'price preview: the tax of the ticket');
  -- a parked ticket the customer left is cancelled, and closing the session is no longer blocked by it
  o := pos.sale_sync(ses, jsonb_build_object('uuid', gen_random_uuid(), 'lines', jsonb_build_array(jsonb_build_object('variant_id', w, 'quantity', 1))));
  perform pg_temp.eq((select state from pos.sale where id = o), 'draft', 'a ticket synced without payment stays parked');
  perform pg_temp.eq(pos.sale_cancel(o, 'Customer left'), 'cancelled', 'a parked ticket is cancelled');
  perform pg_temp.eq(pos.sale_cancel(o), 'cancelled', 'cancelling twice changes nothing');
  o := (select min(id) from pos.sale where session_id = ses);
  je := pos.session_close(ses, 340);
  perform pg_temp.eq((select sum(debit) from accounting.journal_line where journal_entry_id = je), 244.00, 'session entry: 242 sales + 2 cash difference... debit side');
  perform pg_temp.eq((select state from pos.sale where id = o), 'done', 'ticket done after closing');

  -- web shop: cart -> online payment -> order confirmed -> invoice paid
  insert into web.site (name, domain, warehouse_id) values ('Shop site', 'shop.test', (select id from inventory.warehouse where code='WH')) returning id into site;
  update catalog.product set is_published = true where id = 1;
  cart := web.cart_add(site, w, 3, 10);
  perform pg_temp.eq(web.cart_add(site, w, 1, 10), cart, 'cart is reused');
  perform pg_temp.eq((select gross_total from sales.sales_order where id = cart), 484.00, 'cart total 4 widgets incl. VAT');
  insert into accounting.payment_provider (code, name, state, journal_id) values ('demo', 'Demo', 'test', 3) returning id into prov;
  insert into accounting.payment_transaction (provider_id, reference, amount, currency_id, party_id, entity, entity_id) values (prov, 'TX-1', 484, 1, 10, 'sales.sales_order', cart) returning id into tx;
  perform accounting.transaction_done(tx, 'ch_123');
  perform pg_temp.eq((select state from sales.sales_order where id = cart), 'confirmed', 'payment confirms the web order (hook)');
  perform pg_temp.eq((select count(*) from web.shop_product where product_id = 1), 1::bigint, 'shop_product view');

  -- event with paid tickets sold through an order; capacity enforced
  insert into marketing.event (name, period, max_seats) values ('Conf', '[2027-03-01 09:00+00,2027-03-02 18:00+00)', 3) returning id into ev;
  insert into marketing.event_ticket (event_id, name, variant_id, price) values (ev, 'Standard', (select id from catalog.variant where product_id = 2), 150) returning id into tk;
  insert into sales.sales_order (party_id) values (10) returning id into so;
  insert into sales.sales_order_line (order_id, variant_id, quantity, event_ticket_id) values (so, (select id from catalog.variant where product_id = 2), 2, tk);
  update catalog.product set service_creates = 'event_registration' where id = 2;
  perform sales.order_confirm(so);
  perform pg_temp.eq((select registered from marketing.event_stats where event_id = ev), 2::bigint, 'order confirmation registers attendees');
  insert into marketing.event_registration (event_id, name, email) values (ev, 'Walk-in', 'w@test.example');
  begin
    insert into marketing.event_registration (event_id, name) values (ev, 'One too many');
    raise exception 'overbooked';
  exception when sqlstate 'ERP01' then raise notice 'ok  event capacity enforced'; end;
  perform pg_temp.eq(marketing.registration_check_in((select barcode from marketing.event_registration where name = 'Walk-in')) ->> 'status', 'checked_in', 'badge check-in');

  -- mailing
  insert into marketing.mailing_list (name) values ('News') returning id into lst;
  perform marketing.subscribe(lst, 'a@test.io'); perform marketing.subscribe(lst, 'b@test.io'); perform marketing.subscribe(lst, 'c@test.io');
  perform marketing.unsubscribe('c@test.io', lst);
  insert into marketing.mailing (name, subject, body, list_ids) values ('Dec news', 'Hello', '<p>Hi</p>', array[lst]) returning id into ml;
  perform pg_temp.eq(marketing.mailing_send(ml), 2, 'mailing queued for subscribed contacts only');
  update comms.delivery set state = 'read', read_at = now() where address = 'a@test.io';
  perform pg_temp.eq((select opened from marketing.mailing_stats where mailing_id = ml), 1::bigint, 'open tracked from delivery');

  -- survey with scoring
  insert into web.survey (title, scoring, pass_percent) values ('Quiz', 'with_answers', 50) returning id into srv;
  insert into web.survey_question (survey_id, title, kind, options, is_required) values (srv, '2+2?', 'single_choice', '[{"key":"a","label":"3","score":0},{"key":"b","label":"4","score":10}]', true) returning id into q1;
  insert into web.survey_response (survey_id, email) values (srv, 'x@test.example') returning token into resp;
  res := web.survey_submit(resp, jsonb_build_object(q1::text, 'b'));
  perform pg_temp.eq(res ->> 'passed', 'true', 'survey scored and passed');

  -- e-learning
  insert into web.course (name, is_published, karma_on_completion) values ('Onboarding', true, 20) returning id into crs;
  insert into web.course_content (course_id, name, quiz) values (crs, 'Lesson 1', '[{"question":"ok?","answers":[{"text":"no","correct":false},{"text":"yes","correct":true}]}]') returning id into c1;
  perform web.course_enroll(crs, 12);
  perform pg_temp.eq(web.content_complete(c1, '[0]', 12) ->> 'passed', 'false', 'wrong quiz answer');
  perform pg_temp.eq(web.content_complete(c1, '[1]', 12) ->> 'completion_percent', '100', 'course completed');

  -- forum voting moves karma
  insert into web.forum (name) values ('Help') returning id into forum;
  insert into web.forum_post (forum_id, author_id, title, content) values (forum, (select id from core.app_user where login='ada'), 'How?', '...') returning id into post;
  insert into web.karma_log (user_id, delta, reason) values (1, 100, 'seed');
  perform pg_temp.eq(web.forum_vote(post, 1), 1, 'forum upvote');
  perform pg_temp.eq((select karma from web.user_karma where user_id = (select id from core.app_user where login='ada')), 10, 'author gains karma');
end $$;

-- ---------------------------------------------------------------------
-- As a cashier (API user): the drawer's counts and a paid ticket's payments change only through actions, and a ticket
-- is never refunded beyond what it sold
-- ---------------------------------------------------------------------
create or replace function pg_temp.fails(p_sql text, p_code text, msg text) returns void language plpgsql as $$
declare v_detail text; v_state text;
begin
  begin execute p_sql; exception when others then get stacked diagnostics v_detail = pg_exception_detail, v_state = returned_sqlstate; end;
  if coalesce(case when v_state = 'ERP01' then v_detail else v_state end, 'success') <> p_code then
    raise exception 'ASSERT % : expected %, got %', msg, p_code, coalesce(case when v_state = 'ERP01' then v_detail else v_state end, 'success');
  end if;
  raise notice 'ok  %', msg;
end $$;
insert into core.party (id, name, kind) overriding system value values (9301, 'Elsewhere Holdings', 'company') on conflict (id) do nothing;
insert into core.company (id, name, party_id, currency_id, country_id) overriding system value values (9301, 'Elsewhere Holdings', 9301, 1, 1) on conflict (id) do nothing;
insert into core.party (name, kind) values ('Cleo Cashier', 'person') returning id as p_cashier \gset
insert into core.app_user (login, party_id, company_id) values ('cleo.cashier', :p_cashier, 1) returning id as u_cashier \gset
insert into core.user_role select :u_cashier, id from core.role where code = 'pos_user';
select id as w from catalog.variant where product_id = 1 \gset
select id as pm_cash from pos.payment_method where name = 'Cash' order by id limit 1 \gset
select id as pm_card from pos.payment_method where name = 'Card' order by id limit 1 \gset
insert into pos.register (name, warehouse_id, payment_method_ids) values ('Second counter', (select id from inventory.warehouse where code = 'WH'), array[:pm_cash, :pm_card]::bigint[]) returning id as reg \gset
insert into pos.register (name, company_id) values ('Elsewhere till', 9301) returning id as reg_x \gset
select set_config('app.user_id', :'u_cashier', false) \g /dev/null
select core.request_role() as r_cashier \gset
set role :"r_cashier";
select pos.session_open(:reg, 100) as ses \gset
select pg_temp.fails(format('update pos.session set cash_opening = 1000 where id = %s', :ses), 'action_only', 'the opening count is not raised afterwards');
select pg_temp.fails(format('update pos.session set cash_closing_counted = 0 where id = %s', :ses), 'action_only', 'nor is the closing count written directly');
select pg_temp.fails(format('select pos.session_open(%s)', :reg_x), 'not_found', 'another company''s register cannot be opened');
select pos.sale_sync(:ses, jsonb_build_object('uuid', gen_random_uuid(), 'lines', jsonb_build_array(jsonb_build_object('variant_id', :w, 'quantity', 2)),
                                              'payments', jsonb_build_array(jsonb_build_object('payment_method_id', :pm_cash, 'amount', 250)))) as o \gset
select id as l1 from pos.sale_line where sale_id = :o \gset
select pg_temp.fails(format('select pos.sale_sync(%s, %L)', :ses, jsonb_build_object('uuid', gen_random_uuid(), 'lines', jsonb_build_array(jsonb_build_object('variant_id', :w, 'quantity', -3)),
                            'payments', jsonb_build_array(jsonb_build_object('payment_method_id', :pm_cash, 'amount', -363)))), 'quantity_negative', 'goods come back only against the ticket that sold them');
select pg_temp.fails(format('update pos.payment set payment_method_id = %s where sale_id = %s', :pm_card, :o), 'sale_paid', 'a paid cash payment does not become a card payment');
select pg_temp.fails(format('delete from pos.payment where sale_id = %s', :o), 'sale_paid', 'nor disappear');
select pg_temp.fails(format('insert into pos.payment (sale_id, payment_method_id, amount) values (%s, %s, -100)', :o, :pm_cash), 'sale_paid', 'nor is a payment added to a paid ticket');
select pg_temp.fails(format('update pos.sale set tip_amount = 50 where id = %s', :o), 'order_not_draft', 'nor a tip');
select pos.sale_refund(:o) as r1 \gset
select pg_temp.eq((select sum(quantity) from pos.sale_line where sale_id = :r1), -2::numeric, 'a refund takes back what was sold');
select pg_temp.fails(format('select pos.sale_refund(%s)', :o), 'nothing_to_refund', 'a second refund of the whole ticket finds nothing left');
select pg_temp.fails(format('select pos.sale_refund(%s, %L)', :o, jsonb_build_object(:l1::text, 1)), 'refund_exceeds', 'nor any line of it');
select pg_temp.fails(format('update pos.sale_line set quantity = -5 where sale_id = %s', :r1), 'refund_exceeds', 'a refund line takes back no more than was sold');
update pos.sale_line set unit_price = 999 where sale_id = :r1;
select pg_temp.eq((select unit_price from pos.sale_line where sale_id = :r1), (select unit_price from pos.sale_line where id = :l1), 'and at the price it was sold at');
select pos.sale_cancel(:r1) \g /dev/null
select pos.sale_refund(:o, jsonb_build_object(:l1::text, 1)) as r2 \gset
select pos.sale_pay(:r2, jsonb_build_array(jsonb_build_object('payment_method_id', :pm_cash, 'amount', (select gross_total from pos.sale where id = :r2)))) \g /dev/null
select pg_temp.eq((select state from pos.sale where id = :r2), 'paid', 'once the first refund is cancelled, one item is refunded in cash');
select pos.session_close(:ses, 221) \g /dev/null
select pg_temp.eq((select cash_opening || '/' || cash_closing_expected || '/' || cash_closing_counted from pos.session where id = :ses), '100/221.00/221',
                  'the drawer expects the opening count plus the cash taken (242) less the cash refunded (121)');
reset role;
select set_config('app.user_id', '1', false) \g /dev/null
