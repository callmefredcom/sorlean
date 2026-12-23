\set ON_ERROR_STOP 1
-- Granular web + marketing logic: page draft/publish/restore, visitor tracking, cart checkout and
-- reminders, forum karma enforcement and moderation, mailing A/B tests and proofs, event reminders.
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
create or replace function pg_temp.denied(p_sql text, p_code text, msg text) returns void language plpgsql as $$
declare v_code text;
begin
  begin execute p_sql; exception when others then get stacked diagnostics v_code = pg_exception_detail; end;
  if v_code is distinct from p_code then raise exception 'ASSERT % : code %, expected %', msg, coalesce(v_code, 'success'), p_code; end if;
  raise notice 'ok  %', msg;
end $$;

do $$
declare v_site bigint; v_page bigint; v_v1 bigint; v_v2 bigint; v_tok text; v_tok2 text;
        v_cart bigint; v_variant bigint; v_party bigint; v_order sales.sales_order;
        v_forum bigint; v_q bigint; v_a bigint; v_user bigint; v_uparty bigint;
        lst bigint; ml bigint; n int; j jsonb; v_ev bigint; v_reg bigint; v_tmpl bigint;
begin
  -- ── pages: the draft is invisible until published, versions restore
  insert into web.site (company_id, name) values (1, 'T Web') returning id into v_site;
  insert into web.page (site_id, url, name, content) values (v_site, '/t', 'T v1', 'first') returning id into v_page;
  perform pg_temp.eq((select count(*) from web.live_page where id = v_page), 0::bigint, 'an unpublished page is not live');
  perform pg_temp.denied(format('update web.page set is_published = true where id = %s', v_page), 'action_only',
                         'is_published is action-only');
  v_v1 := web.page_publish(v_page);
  perform pg_temp.eq((select content from web.live_page where id = v_page), 'first', 'publishing freezes the draft');
  update web.page set content = 'second draft' where id = v_page;
  perform pg_temp.eq((select content from web.live_page where id = v_page), 'first', 'draft edits stay invisible until the next publish');
  v_v2 := web.page_publish(v_page);
  perform pg_temp.eq((select content from web.live_page where id = v_page), 'second draft', 'the next publish goes live');
  perform pg_temp.eq((select count(*) from web.page_version where page_id = v_page), 2::bigint, 'each publish is one frozen version');
  perform web.page_restore(v_v1);
  perform pg_temp.eq((select content from web.page where id = v_page), 'first', 'restore copies a version back into the draft');
  perform pg_temp.eq((select content from web.live_page where id = v_page), 'second draft', '... without touching what is live');
  perform web.page_publish(v_page, now() + interval '1 day');
  perform pg_temp.eq((select count(*) from web.live_page where id = v_page), 0::bigint, 'a scheduled publish is dark until its time');
  perform web.page_unpublish(v_page);
  perform pg_temp.eq((select is_published from web.page where id = v_page), false, 'unpublish takes the page offline');

  -- ── visitor tracking: upsert by token, visits counted after 30 idle minutes
  v_tok := web.visit(v_site, '/t', null, v_page);
  v_tok2 := web.visit(v_site, '/t/second', v_tok);
  perform pg_temp.eq(v_tok = v_tok2, true, 'the same token keeps the same visitor');
  perform pg_temp.eq((select count(*) from web.page_view v join web.visitor w on w.id = v.visitor_id where w.token = v_tok), 2::bigint, 'each call records one page view');
  perform pg_temp.eq((select visit_count from web.visitor where token = v_tok), 1, 'quick follow-up views are one visit');
  update web.visitor set last_seen_at = now() - interval '2 hours' where token = v_tok;
  perform web.visit(v_site, '/t/back', v_tok);
  perform pg_temp.eq((select visit_count from web.visitor where token = v_tok), 2, 'coming back after 30 minutes counts a new visit');

  -- ── checkout: an anonymous cart becomes a customer's order
  select v.id into v_variant from catalog.variant v join catalog.product p on p.id = v.product_id
   where p.is_published and p.can_sell and v.active limit 1;
  insert into core.party (name, kind, company_id) values ('T Public', 'person', 1) returning id into v_uparty;
  insert into core.app_user (login, party_id, kind, company_id) values ('t.public', v_uparty, 'public', 1);
  perform set_config('app.user_id', '', true);   -- an anonymous shopper
  v_tok := web.visit(v_site, '/shop');
  v_cart := web.cart_add(v_site, v_variant, 2, null, v_tok);
  select * into v_order from sales.sales_order where id = v_cart;
  perform pg_temp.eq((select kind from core.app_user u where u.party_id = v_order.party_id limit 1), 'public', 'an anonymous cart sits on the public party');
  perform pg_temp.denied(format('select web.cart_checkout(%s, ''not-an-email'', null, null, null, null, null, null, %L)', v_cart, v_tok),
                         'email_invalid', 'checkout refuses a bad address');
  perform pg_temp.denied(format('select web.cart_checkout(%s, ''t.buyer@shop.example'', ''T Buyer'', null, null, null, null, null, ''wrong-token'')', v_cart),
                         'not_found', 'a stranger without the visitor token cannot claim the cart');
  v_party := web.cart_checkout(v_cart, 't.buyer@shop.example', 'T Buyer', '+32 2 000', 'Rue 1', '1000', 'Brussels', 'BE', v_tok);
  perform pg_temp.eq((select party_id from sales.sales_order where id = v_cart), v_party, 'checkout moves the cart to the identified customer');
  perform pg_temp.eq((select email::text from core.party where id = v_party), 't.buyer@shop.example', 'the party is created from the checkout form');
  perform pg_temp.eq(web.cart_checkout(v_cart, 't.buyer@shop.example', null, null, null, null, null, null, v_tok), v_party,
                     'checking out again with the same address reuses the party');
  perform set_config('app.user_id', '1', true);

  -- ── abandoned carts: reminded once, only identified ones, only with the template
  perform pg_temp.eq(web.cart_remind('0 minutes'), 0, 'no template, no reminders');
  insert into comms.template (code, name, entity, subject, body) values ('web.cart_reminder', 'Cart reminder', 'sales.sales_order', 'Still thinking it over?', 'Your cart {{name}} is waiting.');
  perform pg_temp.eq(web.cart_remind('0 minutes'), 1, 'an identified idle cart gets one reminder');
  perform pg_temp.eq((select cart_reminder_sent_at is not null from sales.sales_order where id = v_cart), true, 'the reminder is recorded on the cart');
  perform pg_temp.eq(web.cart_remind('0 minutes'), 0, 'never a second reminder');

  -- ── forum: karma gates posting, moderation respects the rules
  insert into web.forum (site_id, name) values (v_site, 'T Forum') returning id into v_forum;
  insert into core.party (name, kind, company_id) values ('T Member', 'person', 1) returning id into v_uparty;  -- reuse of the variable is deliberate
  insert into core.app_user (login, party_id, kind, company_id) values ('t.member', v_uparty, 'portal', 1) returning id into v_user;
  insert into web.forum_post (forum_id, title, content) values (v_forum, 'Staff question', 'Staff may always post.') returning id into v_q;
  perform set_config('app.user_id', v_user::text, true);
  perform pg_temp.denied(format('insert into web.forum_post (forum_id, title, content) values (%s, ''No karma'', ''x'')', v_forum),
                         'karma_insufficient', 'a newcomer below the ask threshold cannot ask');
  perform web.add_karma(v_user, 10, 'test seed');
  insert into web.forum_post (forum_id, parent_id, content) values (v_forum, v_q, 'An answer.') returning id into v_a;
  perform pg_temp.denied(format('select web.forum_post_moderate(%s, ''closed'')', v_q),
                         'karma_insufficient', 'closing someone else''s post needs close_others karma');
  perform set_config('app.user_id', '1', true);
  perform web.forum_post_moderate(v_q, 'closed', 'resolved');
  perform pg_temp.eq((select state from web.forum_post where id = v_q), 'closed', 'staff close a post');
  perform pg_temp.denied(format('update web.forum_post set state = ''active'' where id = %s', v_q), 'action_only', 'forum state is action-only');

  -- ── mailings: proof send, then an A/B test that pauses and sends the winner
  insert into marketing.mailing_list (name) values ('T List') returning id into lst;
  for n in 1..20 loop perform marketing.subscribe(lst, format('t.sub%s@list.example', n)); end loop;
  insert into marketing.mailing (name, subject, body, list_ids, ab_test)
  values ('T AB', 'Subject A', 'Hello {{name}}', array[lst], '{"subject_b": "Subject B", "percent": 40}') returning id into ml;
  perform marketing.mailing_test(ml, 'proof@staff.example');
  perform pg_temp.eq((select count(*) from comms.delivery d join comms.message m on m.id = d.message_id
                       where m.entity = 'marketing.mailing' and m.entity_id = ml and m.subject like '[test]%'), 1::bigint,
                     'a proof goes to one address without touching the recipients');
  perform pg_temp.eq(marketing.mailing_send(ml), 8, 'A/B: only the sample is queued (40% of 20)');
  perform pg_temp.eq((select state from marketing.mailing where id = ml), 'ab_testing', 'the mailing waits for the winner');
  perform pg_temp.eq((select count(distinct variant) from marketing.mailing_delivery where mailing_id = ml and variant is not null), 2::bigint,
                     'the sample splits over both subjects');
  -- variant b opens better
  update marketing.mailing_delivery set status = 'opened', opened_at = now() where mailing_id = ml and variant = 'b';
  update marketing.mailing_delivery set status = 'sent', sent_at = now() where mailing_id = ml and variant = 'a';
  j := marketing.mailing_send_winner(ml);
  perform pg_temp.eq(j ->> 'winner', 'b', 'the better subject wins');
  perform pg_temp.eq((j ->> 'recipients')::int, 12, 'the remaining recipients get the winner');
  perform pg_temp.eq((select state from marketing.mailing where id = ml), 'sending', 'the mailing moves on to sending');
  perform pg_temp.denied(format('select marketing.mailing_send_winner(%s)', ml), 'mailing_state', 'the winner can only be sent once');

  -- ── event reminders: configured on the event, sent once per registration
  insert into comms.template (code, name, entity, subject, body) values ('t.event_reminder', 'Event reminder', 'marketing.event_registration', 'See you soon', 'Hi {{name}}');
  insert into marketing.event (company_id, name, period, reminders)
  values (1, 'T Conf', tstzrange(now() + interval '12 hours', now() + interval '18 hours'),
          '[{"offset": 24, "unit": "hour", "when": "before_event", "template_code": "t.event_reminder"}]') returning id into v_ev;
  insert into marketing.event_registration (event_id, party_id, state) values (v_ev, v_party, 'confirmed') returning id into v_reg;
  perform pg_temp.eq(marketing.event_remind(), 1, 'a confirmed registration inside the window is reminded');
  perform pg_temp.eq(marketing.event_remind(), 0, 'never twice for the same reminder');
  perform pg_temp.eq((select count(*) from marketing.event_reminder_sent where registration_id = v_reg), 1::bigint, 'the send is recorded');

  -- ── registration answers unpivot
  update marketing.event set questions = '[{"key": "diet", "title": "Dietary needs"}]' where id = v_ev;
  update marketing.event_registration set answers = '{"diet": "vegetarian"}' where id = v_reg;
  perform pg_temp.eq((select answer #>> '{}' from marketing.registration_answer where registration_id = v_reg and question_key = 'diet'),
                     'vegetarian', 'answers unpivot one row per question');
end $$;

-- ── one company's site and audience are not another's: pages, visitors and newsletter contacts belong to a company
begin;
insert into web.site (company_id, name) values (2, 'Other Web') returning id as other_site \gset
insert into web.page (site_id, url, name, content, password_hash) values (:other_site, '/members', 'Members', 'other company draft', crypt('pw', gen_salt('bf'))) returning id as other_page \gset
select web.visit(:other_site, '/members') as other_tok \gset
insert into marketing.mailing_list (name, company_id) values ('Other news', 2) returning id as other_list \gset
insert into marketing.mailing_list (name, company_id) values ('Acme news', 1) returning id as acme_list \gset
select marketing.subscribe(:other_list, 'shared.reader@news.example', 'Shared Reader') \g /dev/null
select marketing.subscribe(:acme_list, 'shared.reader@news.example', 'Shared Reader') \g /dev/null
select pg_temp.eq((select array_agg(company_id order by company_id) from marketing.contact where email = 'shared.reader@news.example'), '{1,2}'::bigint[],
                  'subscribing to two companies'' lists makes one contact in each company''s audience');
select pg_temp.eq((select company_id from web.page where id = :other_page) || '/' || (select company_id from web.visitor where token = :'other_tok'), '2/2',
                  'a page and a visitor take the company of their site');
insert into core.party (name, kind, company_id) values ('Mia Marketer', 'person', 1) returning id as mia_party \gset
insert into core.app_user (login, party_id, kind, company_id) values ('mia.marketer', :mia_party, 'internal', 1) returning id as mia \gset
insert into core.user_role (user_id, role_id) select :mia, id from core.role where code in ('employee', 'marketing_user');
select set_config('app.user_id', :'mia', false), set_config('app.company_ids', '1', false) \g /dev/null
set role erp_api;
select pg_temp.eq((select count(*) from web.page where id = :other_page), 0::bigint, 'a marketer of Acme does not see another company''s pages');
select pg_temp.eq((select count(*) from web.visitor where company_id = 2), 0::bigint, 'nor its visitors');
select pg_temp.eq((select count(*) from marketing.contact where email = 'shared.reader@news.example'), 1::bigint, 'nor its newsletter contacts, only Acme''s own');
select pg_temp.eq((select count(*) from web.page p join web.site s on s.id = p.site_id where s.company_id = 1) > 0, true, 'Acme''s pages stay in sight');
reset role;
select pg_temp.eq(has_column_privilege('erp_api', 'web.page', 'password_hash', 'select') or has_column_privilege('erp_api', 'web.visitor', 'token', 'select')
                  or has_column_privilege('erp_api', 'web.survey', 'access_token', 'select') or has_column_privilege('erp_api', 'web.survey_response', 'token', 'select')
                  or has_column_privilege('erp_api', 'core.attachment', 'access_token', 'select'), false,
                  'page password hashes and visitor, survey, response and file tokens are never returned by the API');
-- the tokens a flow needs are handed over by its action
insert into web.survey (title, company_id, access) values ('Acme feedback', 1, 'token') returning id as acme_survey \gset
select set_config('app.user_id', :'mia', false), set_config('app.company_ids', '1', false) \g /dev/null
set role erp_api;
select web.survey_invite(:acme_survey, 'participant@feedback.example') as invite \gset
select pg_temp.eq(length(:'invite'::jsonb ->> 'token') > 10 and web.survey_link(:acme_survey) is not null, true, 'an invitation gives its response token once, and the survey''s link to those who may change it');
select pg_temp.eq((web.survey_submit(:'invite'::jsonb ->> 'token', '{}') ->> 'passed'), null::text, 'the participant answers with that token');
reset role;
rollback;
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null

-- ── a template's code is the company's own: another company may use it, the same company may not, and sending by code
--    takes the company's template before a shared one of the same code
insert into core.party (name, kind) values ('Template Other Co', 'company') returning id as tco_party \gset
insert into core.company (name, party_id, currency_id, country_id) values ('Template Other Co', :tco_party, 1, 1) returning id as tco \gset
insert into comms.template (code, name, entity, subject, body, company_id) values ('web.cart_reminder', 'Cart reminder', 'sales.sales_order', 'Still there?', 'Your cart {{name}}', :tco);
select pg_temp.eq((select count(*) from comms.template where code = 'web.cart_reminder'), 2::bigint, 'another company has a cart reminder template of its own under the same code');
do $$ begin
  insert into comms.template (code, name, entity, subject, body, company_id) values ('web.cart_reminder', 'Cart reminder again', 'sales.sales_order', 's', 'b', 1);
  raise exception 'ASSERT a second template with the same code in the same company was accepted';
exception when unique_violation then raise notice 'ok  the same company cannot have two templates under one code'; end $$;
insert into comms.template (code, name, entity, subject, body, company_id) values ('t.shared', 'Shared note', 'sales.sales_order', 'From the platform', 'Hello {{name}}', null);
insert into comms.template (code, name, entity, subject, body, company_id) values ('t.shared', 'Own note', 'sales.sales_order', 'From Acme', 'Hello {{name}}', 1);
select comms.send_template('t.shared', (select min(id) from sales.sales_order where company_id = 1)) as tmsg \gset
select pg_temp.eq((select subject from comms.message where id = :tmsg), 'From Acme', 'sending by code takes the company''s own template before the shared one');
