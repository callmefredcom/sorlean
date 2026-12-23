\set ON_ERROR_STOP 1
-- The buyers' hub (sql/34_hub.sql): an enquiry from /contact becomes a CRM lead, with its refusals and its cap.
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
create or replace function pg_temp.code(q text) returns text language plpgsql as $$
declare d text;
begin execute q; return null;
exception when others then get stacked diagnostics d = pg_exception_detail; return coalesce(nullif(d, ''), split_part(sqlerrm, ':', 1)); end $$;

do $$
declare v_co bigint := 1; v_team bigint; v_owner bigint; v_site bigint; j jsonb; l crm.lead; n int;
begin

  -- 1. a plain enquiry, no site: a shared lead the platform administrators see, with the message, the people count and the page
  j := web.enquiry_submit('Ada Owner', 'ada@hub.example', 'We run on spreadsheets and want to stop.', 'Ada Trading', 25, '/for/wholesale-distribution', 'en');
  perform pg_temp.eq(j ->> 'received', 'true', 'an enquiry is received');
  select * into l from crm.lead where email = 'ada@hub.example' and source = 'hub';
  perform pg_temp.eq(l.type, 'lead', 'it is a lead, not an opportunity');
  perform pg_temp.eq(l.company_id is null, true, 'with no site it belongs to no company (shared, kept by platform administrators)');
  perform pg_temp.eq(l.contact_name, 'Ada Owner', 'the person is the contact');
  perform pg_temp.eq(l.company_name, 'Ada Trading', 'the company name is kept');
  perform pg_temp.eq(l.name like 'Ada Trading%', true, 'the lead is named after the company');
  perform pg_temp.eq(l.medium, 'contact-form', 'the medium says where it came from');
  perform pg_temp.eq(l.lang, 'en', 'the language of the page is kept');
  perform pg_temp.eq(position('People: 25' in l.description) > 0 and position('Page: /for/wholesale-distribution' in l.description) > 0, true,
                     'the message carries the people count and the page');
  perform pg_temp.eq((select count(*) from core.event where topic = 'crm.lead.captured' and entity_id = l.id), 1::bigint, 'the lead captured event is emitted');

  -- 2. refusals name the field
  perform pg_temp.eq(pg_temp.code($q$select web.enquiry_submit('', 'x@hub.example', 'hello')$q$), 'name_required', 'a name is required');
  perform pg_temp.eq(pg_temp.code($q$select web.enquiry_submit('Bo', 'not-an-address', 'hello')$q$), 'email_invalid', 'the address must look like one');
  perform pg_temp.eq(pg_temp.code($q$select web.enquiry_submit('Bo', 'bo@hub.example', '   ')$q$), 'message_required', 'a message is required');
  perform pg_temp.eq(pg_temp.code($q$select web.enquiry_submit('Bo', 'bo@hub.example', 'hello', null, 0)$q$), 'seats_invalid', 'the people count is 1 to 500');
  perform pg_temp.eq((select count(*) from crm.lead where source = 'hub'), 1::bigint, 'a refused enquiry leaves no lead');

  -- 3. the cap: three messages per address per hour, whatever the page
  perform web.enquiry_submit('Ada Owner', 'ada@hub.example', 'second message', null, null, '/cost');
  perform web.enquiry_submit('Ada Owner', 'ada@hub.example', 'third message', null, null, '/why');
  perform pg_temp.eq(pg_temp.code($q$select web.enquiry_submit('Ada Owner', 'ada@hub.example', 'fourth message')$q$), 'too_many_messages', 'the fourth message in an hour is refused');
  perform pg_temp.eq((select count(*) from crm.lead where email = 'ada@hub.example' and source = 'hub'), 3::bigint, 'three were kept');

  -- 4. with a site, the lead goes to the site's company, team and salesperson
  select id into v_team from crm.team where company_id = v_co limit 1;
  if v_team is null then insert into crm.team (name, company_id) values ('Hub sales', v_co) returning id into v_team; end if;
  insert into web.site (name, company_id, team_id, active) values ('Hub site', v_co, v_team, true) returning id into v_site;
  j := web.enquiry_submit('Ben Buyer', 'ben@hub.example', 'How much for 30 people?', 'Ben & Co', 30, '/cost', 'fr', v_site);
  select * into l from crm.lead where email = 'ben@hub.example' and source = 'hub';
  perform pg_temp.eq(l.company_id, v_co, 'with a site the lead belongs to the site''s company');
  perform pg_temp.eq(l.team_id, v_team, 'and to its sales team');
  perform pg_temp.eq(l.site_id, v_site, 'and remembers the site');
  perform pg_temp.eq(l.lang, 'fr', 'a French page gives a French lead');
end $$;

-- 5. the function is gateway plumbing: the API role may call it, nobody else may call it without being granted
select pg_temp.eq(has_function_privilege('erp_api', 'web.enquiry_submit(text, text, text, text, int, text, text, bigint)', 'execute'), true, 'erp_api may submit enquiries');
select pg_temp.eq((select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                    where n.nspname = 'web' and p.proname = 'enquiry_submit' and obj_description(p.oid) like '@action%'), 0::bigint, 'it is not published as an action');
