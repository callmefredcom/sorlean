-- The living bike company tells its own story (commit e329ef1, which changed sql/17_demo.sql without a migration):
--   * demo.st and demo.stl read a text or a list from the blueprint's story, with Northwind's text as the fallback.
--   * the seed functions of chatter, CRM, HR operations, inventory, manufacturing, point of sale, projects and sales
--     read their names and notes through them, so a blueprint with a story (demo/alive.json) gets its own words.
-- Demo data only: no business table changes.

create or replace function demo.st(p_bp jsonb, p_path text, p_default text) returns text language sql immutable as
$$ select demo.bp(p_bp, 'story.' || p_path, p_default) $$;

create or replace function demo.stl(p_bp jsonb, p_path text, p_default text[]) returns text[] language sql immutable as $$
  select case when jsonb_typeof(p_bp #> string_to_array('story.' || p_path, '.')) = 'array' and jsonb_array_length(p_bp #> string_to_array('story.' || p_path, '.')) = cardinality(p_default)
              then array(select jsonb_array_elements_text(p_bp #> string_to_array('story.' || p_path, '.'))) else p_default end
$$;

create or replace function demo.seed_chatter(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  r record; n int := 0; v_author bigint; v_owner_party bigint; v_contact bigint; v_at timestamptz; v_type bigint; v_msgs int := 0; v_acts int := 0; v_att int := 0; v_cal bigint;
  mgr_p bigint := demo.user_party(demo.sales_manager(p_company)); admin_p bigint := demo.user_party(demo.admin(p_company));
  hana_p bigint := demo.user_party(coalesce(demo.user_by_role(p_company, 'hr_officer'), demo.admin(p_company))); alex_p bigint := demo.user_party(coalesce(demo.user_by_role(p_company, 'accountant'), demo.admin(p_company)));
  will_p bigint := demo.user_party(coalesce(demo.user_by_role(p_company, 'inventory_user'), demo.admin(p_company)));
  u_alex bigint := coalesce(demo.user_by_role(p_company, 'accountant'), demo.admin(p_company)); u_hana bigint := coalesce(demo.user_by_role(p_company, 'hr_officer'), demo.admin(p_company));
  u_will bigint := coalesce(demo.user_by_role(p_company, 'inventory_user'), demo.admin(p_company)); u_mgr bigint := demo.sales_manager(p_company); v_key bigint; v_name text;
begin
  select name into v_name from core.company where id = p_company;
  select party_id into v_key from demo.customers(p_company) order by idx limit 1;
  -- orders: customer-facing comments and internal notes
  for r in select o.id, b.at::date as d, o.state, o.owner_id, o.party_id, o.name from sales.sales_order o join demo.backdate b on b.entity = 'sales.sales_order' and b.entity_id = o.id where o.company_id = p_company and o.site_id is null order by o.id loop
    v_owner_party := coalesce(demo.user_party(r.owner_id), mgr_p);
    v_contact := demo.contact_of(core.account_holder(r.party_id));
    insert into comms.follower (entity, entity_id, party_id) values ('sales.sales_order', r.id, v_owner_party), ('sales.sales_order', r.id, v_contact) on conflict do nothing;
    if r.id % 3 = 0 or core.account_holder(r.party_id) = v_key then
      v_at := demo.ts(r.d);
      insert into comms.message (entity, entity_id, kind, author_id, subject, body, body_format, sent_at, created_at, company_id)
      values ('sales.sales_order', r.id, 'comment', v_owner_party, 'Quotation ' || r.name,
              format('<p>Dear %s,</p><p>Please find attached our quotation %s. %s</p><p>Kind regards,</p>', split_part((select name from core.party where id = v_contact), ' ', 1), r.name,
                     demo.pick(array['Delivery can be scheduled within two weeks of your confirmation.', 'As discussed, installation by our technicians is included.', 'The prices include the framework discount agreed for this year.'])),
              'html', v_at, v_at, p_company);
      v_msgs := v_msgs + 1;
      if r.state not in ('draft','cancelled') then
        v_at := demo.ts(r.d + 1);
        insert into comms.message (entity, entity_id, kind, author_id, body, body_format, sent_at, created_at, company_id)
        values ('sales.sales_order', r.id, 'comment', v_contact, demo.pick(array['<p>Thanks, looks good. Could you confirm the delivery date?</p>', '<p>Approved on our side — PO follows by e-mail.</p>',
                '<p>Can you split the delivery over two days? Our lift is small.</p>', '<p>Please send the invoice to our accounts payable address.</p>']), 'html', v_at, v_at, p_company);
        v_msgs := v_msgs + 1;
      end if;
    end if;
    if r.id % 4 = 1 then
      v_at := demo.ts(r.d + 1);
      insert into comms.message (entity, entity_id, kind, author_id, body, body_format, sent_at, created_at, company_id)
      values ('sales.sales_order', r.id, 'note', v_owner_party, demo.pick(demo.stl(p_blueprint, 'chatter.order_notes', array['Customer asked for delivery before the end of the month — checked with the warehouse, stock is fine.',
              'Margin is thin on this one; the 10% discount was approved.', 'Competitor offered 5% less on the chairs, we held our price because installation is included.',
              'Credit check OK. Payment history good.', 'Call the facility manager before delivery, the building has restricted access.', 'Upsell opportunity: they are moving a second site next year.'])),
              'text', v_at, v_at, p_company);
      v_msgs := v_msgs + 1;
    end if;
  end loop;
  -- leads: internal notes and some e-mails
  for r in select l.id, l.owner_id, l.party_id, b.at::date as created, l.status from crm.lead l join demo.backdate b on b.entity = 'crm.lead' and b.entity_id = l.id
            where l.company_id = p_company and l.deleted_at is null and (l.id % 2 = 0 or l.status = 'won') loop
    v_author := coalesce(demo.user_party(r.owner_id), mgr_p);
    v_at := demo.ts(r.created + 3);
    insert into comms.follower (entity, entity_id, party_id) values ('crm.lead', r.id, v_author) on conflict do nothing;
    insert into comms.message (entity, entity_id, kind, author_id, body, body_format, sent_at, created_at, company_id)
    values ('crm.lead', r.id, 'note', v_author, demo.pick(demo.stl(p_blueprint, 'chatter.lead_notes', array['First call done. Decision maker is the CFO, budget is confirmed for Q2.', 'They visited the showroom and liked the sit-stand desks and the acoustic panels.',
            'Sent the reference list. Follow up next Tuesday.', 'Tender published — deadline in three weeks. Need the ergonomic certificates.', 'Price is the main concern; propose the leasing option.',
            'Met at the facility management fair. Warm lead.'])), 'text', v_at, v_at, p_company);
    v_msgs := v_msgs + 1;
    if r.party_id is not null and r.id % 4 = 0 then
      v_at := demo.ts(r.created + 6);
      insert into comms.message (entity, entity_id, kind, author_id, subject, body, body_format, sent_at, created_at, company_id)
      values ('crm.lead', r.id, 'email_out', v_author, 'Follow-up on our meeting', '<p>' || demo.st(p_blueprint, 'chatter.follow_up', 'Thank you for your time yesterday. As promised, here is a first budget estimate and the product sheets. Happy to arrange a showroom visit.') || '</p>', 'html', v_at, v_at, p_company);
      v_msgs := v_msgs + 1;
    end if;
  end loop;
  -- HR: confidential notes on contracts, interview feedback on applicants
  for r in select ct.id, e.name, lower(ct.valid) as start, ct.kind, (row_number() over (order by ct.id)) as rn from hr.contract ct join hr.employee e on e.id = ct.employee_id
            where ct.company_id = p_company and ct.state = 'running' and e.active order by ct.id limit 4 loop
    v_at := demo.ts(case when r.start > current_date - 300 then r.start - 10 else current_date - 120 end);
    insert into comms.message (entity, entity_id, kind, author_id, body, body_format, sent_at, created_at, company_id)
    values ('hr.contract', r.id, 'note', hana_p, (array['Salary review: agreed +6% from April. New contract version signed by both parties.', 'Annual review done. Company car category upgraded. Next review in 12 months.',
            'Forklift certificate renewed; +6% after successful evaluation.', case when r.kind = 'fixed_term' then 'Fixed-term contract (replacement during maternity leave). Discuss conversion two months before the end date.' else 'Onboarding completed; probation review positive.' end])[r.rn],
            'text', v_at, v_at, p_company);
    v_msgs := v_msgs + 1;
  end loop;
  for r in select a.id, b.at::date as d, a.name, a.status from hr.applicant a join demo.backdate b on b.entity = 'hr.applicant' and b.entity_id = a.id where a.company_id = p_company and a.id % 2 = 0 loop
    v_at := demo.ts(r.d + 4);
    insert into comms.message (entity, entity_id, kind, author_id, body, body_format, sent_at, created_at, company_id)
    values ('hr.applicant', r.id, 'note', hana_p, demo.pick(array['First interview: clear motivation, relevant experience. Invite for a second round with the team lead.',
            'Phone screening done. Salary expectation slightly above the band; discuss benefits.', 'References checked, both positive.']), 'text', v_at, v_at, p_company);
    v_msgs := v_msgs + 1;
  end loop;
  -- accounting: overdue invoices
  for r in select m.id, m.due_on from accounting.journal_entry m where m.company_id = p_company and m.type = 'customer_invoice' and m.state = 'posted' and m.payment_status in ('not_paid','partial') and m.due_on < current_date - 10 order by m.id limit 8 loop
    v_at := demo.ts(r.due_on + 7);
    insert into comms.message (entity, entity_id, kind, author_id, body, body_format, sent_at, created_at, company_id)
    values ('accounting.journal_entry', r.id, 'note', alex_p, 'First reminder sent. Customer says the invoice is in their approval workflow.', 'text', v_at, v_at, p_company);
    v_msgs := v_msgs + 1;
  end loop;
  -- operations: production, maintenance, tasks
  for r in select p.id, b.at::date as d, p.state from mfg.production_order p join demo.backdate b on b.entity = 'mfg.production_order' and b.entity_id = p.id where p.company_id = p_company and p.kind = 'manufacture' and p.state in ('done','in_progress') loop
    v_at := demo.ts(r.d + 1);
    insert into comms.message (entity, entity_id, kind, author_id, body, body_format, sent_at, created_at, company_id)
    values ('mfg.production_order', r.id, 'note', will_p, case r.state when 'done' then demo.st(p_blueprint, 'chatter.production_done', 'Quality check passed; booths wrapped and labelled for the customer.')
                                                               else demo.st(p_blueprint, 'chatter.production_waiting', 'Waiting for the headsets from receiving before the packing can finish.') end, 'text', v_at, v_at, p_company);
    v_msgs := v_msgs + 1;
  end loop;
  for r in select m.id from mfg.maintenance_request m where m.company_id = p_company and m.kind = 'corrective' order by m.id limit 2 loop
    v_at := demo.ts(current_date - 1);
    insert into comms.message (entity, entity_id, kind, author_id, body, body_format, sent_at, created_at, company_id)
    values ('mfg.maintenance_request', r.id, 'comment', will_p, 'Technician booked; parts ordered from the supplier.', 'text', v_at, v_at, p_company);
    v_msgs := v_msgs + 1;
  end loop;
  for r in select t.id, t.owner_id, lower(t.planned)::date as d from project.task t join project.project p on p.id = t.project_id where p.company_id = p_company and t.state = 'done' and t.planned is not null and t.id % 2 = 0 loop
    v_at := demo.ts(r.d + 8);
    insert into comms.message (entity, entity_id, kind, author_id, body, body_format, sent_at, created_at, company_id)
    values ('project.task', r.id, 'comment', coalesce(demo.user_party(r.owner_id), admin_p), demo.pick(array['Done. Photos in the shared folder.', 'Finished a day early; customer signed the checklist.', 'Completed; two snags noted for the final walkthrough.']), 'text', v_at, v_at, p_company);
    v_msgs := v_msgs + 1;
  end loop;
  insert into comms.rating (entity, entity_id, party_id, rated_party_id, score, feedback, answered_at)
  select 'project.task', t.id, demo.contact_of(p.party_id), demo.user_party(t.owner_id), (array[5, 4, 5])[1 + (t.id % 3)::int], 'Professional and tidy work.', least(now(), upper(t.planned) + interval '2 days')
    from project.task t join project.project p on p.id = t.project_id where p.company_id = p_company and p.party_id is not null and t.state = 'done' and t.id % 3 = 0;
  -- website: comments under blog posts and forum questions
  for r in select bp.id, bp.published_at from web.blog_post bp join web.blog b on b.id = bp.blog_id join web.site s on s.id = b.site_id where s.company_id = p_company and bp.is_published order by bp.id limit 3 loop
    insert into comms.message (entity, entity_id, kind, author_id, body, body_format, sent_at, created_at, company_id)
    select 'web.blog_post', r.id, 'comment', demo.contact_of(c.party_id), x.body, 'text', r.published_at + (x.n * interval '1 day'), r.published_at + (x.n * interval '1 day'), p_company
      from (values (1, 'Very useful, thanks. We are planning exactly this for our new floor.'), (3, 'Could you share the measurement method?')) x(n, body) join lateral (select party_id from demo.customers(p_company) order by md5(r.id::text || x.n::text) limit 1) c on true;
    v_msgs := v_msgs + 2;
  end loop;
  for r in select f.id, f.created_at from web.forum_post f join web.forum fo on fo.id = f.forum_id join web.site s on s.id = fo.site_id where s.company_id = p_company and f.parent_id is null order by f.id limit 2 loop
    insert into comms.message (entity, entity_id, kind, author_id, body, body_format, sent_at, created_at, company_id)
    values ('web.forum_post', r.id, 'comment', mgr_p, 'Good question — moved it to the right category.', 'text', now() - interval '20 days', now() - interval '20 days', p_company);
    v_msgs := v_msgs + 1;
  end loop;

  -- attachments: quotations and signed orders as PDF, delivery notes, a signed contract, CVs, expense receipts
  insert into core.attachment (entity, entity_id, name, mime_type, size_bytes, sha256, content, company_id, created_at)
  select 'sales.sales_order', o.id, o.name || ' – Quotation.pdf', 'application/pdf', octet_length(b), encode(sha256(b), 'hex'), b, p_company, o.at
    from (select o.*, bd.at, convert_to('%PDF-1.4' || E'\n' || '% ' || v_name || ' quotation ' || o.name || E'\n' || '%%EOF', 'UTF8') as b from sales.sales_order o join demo.backdate bd on bd.entity = 'sales.sales_order' and bd.entity_id = o.id
           where o.company_id = p_company and o.state in ('sent','confirmed') and o.id % 5 = 0) o;
  insert into core.attachment (entity, entity_id, name, mime_type, size_bytes, sha256, content, company_id, created_at)
  select 'sales.sales_order', o.id, 'Signed purchase order ' || coalesce(o.client_ref, o.name) || '.pdf', 'application/pdf', octet_length(b), encode(sha256(b), 'hex'), b, p_company, least(now(), o.at + interval '1 day')
    from (select o.*, bd.at, convert_to('%PDF-1.4' || E'\n' || '% Customer purchase order ' || coalesce(o.client_ref, '') || E'\n' || '%%EOF', 'UTF8') as b from sales.sales_order o join demo.backdate bd on bd.entity = 'sales.sales_order' and bd.entity_id = o.id
           where o.company_id = p_company and o.client_ref is not null and o.state = 'confirmed' and o.id % 3 = 0) o;
  insert into core.attachment (entity, entity_id, name, mime_type, size_bytes, sha256, content, company_id)
  select 'sales.sales_order', o.id, 'delivery-note.txt', 'text/plain', octet_length(b), encode(sha256(b), 'hex'), b, p_company
    from (select o.*, convert_to('Delivered and assembled. Signed for by reception. ' || o.name, 'UTF8') as b from sales.sales_order o where o.company_id = p_company and o.delivery_status = 'full' order by o.id limit 3) o;
  insert into core.attachment (entity, entity_id, name, mime_type, size_bytes, sha256, content, company_id)
  select 'hr.contract', ct.id, 'Employment contract – ' || e.name || ' (signed).pdf', 'application/pdf', octet_length(b), encode(sha256(b), 'hex'), b, p_company
    from (select ct.*, convert_to('%PDF-1.4' || E'\n' || '% Employment contract amendment, salary +6% from April' || E'\n' || '%%EOF', 'UTF8') as b from hr.contract ct where ct.company_id = p_company and ct.state = 'running') ct
    join hr.employee e on e.id = ct.employee_id where e.user_id is not null order by ct.id limit 1;
  insert into core.attachment (entity, entity_id, name, mime_type, size_bytes, sha256, content, company_id)
  select 'hr.applicant', a.id, 'CV – ' || a.name || '.pdf', 'application/pdf', octet_length(b), encode(sha256(b), 'hex'), b, p_company
    from (select a.*, convert_to('%PDF-1.4' || E'\n' || '% Curriculum vitae ' || a.name || E'\n' || '%%EOF', 'UTF8') as b from hr.applicant a where a.company_id = p_company) a;
  insert into core.attachment (entity, entity_id, name, mime_type, size_bytes, sha256, content, company_id)
  select 'hr.expense', x.id, 'receipt.jpg', 'image/jpeg', octet_length(b), encode(sha256(b), 'hex'), b, p_company
    from (select x.*, decode('ffd8ffe000104a46494600010100000100010000ffd9', 'hex') as b from hr.expense x where x.company_id = p_company and x.state <> 'draft') x;
  get diagnostics v_att = row_count;
  select count(*) into v_att from core.attachment where company_id = p_company;

  -- activities (to-dos, calls, meetings) and a few that were completed
  for r in select l.id, l.owner_id from crm.lead l where l.company_id = p_company and l.status = 'open' and l.owner_id is not null and l.deleted_at is null order by l.id loop
    n := n + 1;
    continue when n % 2 = 0;
    v_type := (select id from comms.activity_type where code = (array['call','email','meeting','todo'])[1 + n % 4]);
    insert into comms.activity (entity, entity_id, type_id, summary, due_on, owner_id, company_id)
    values ('crm.lead', r.id, v_type, (array['Call back about budget','Send product sheets and references','Showroom visit','Prepare quotation'])[1 + n % 4], current_date + (n % 17) - 6, r.owner_id, p_company);
    v_acts := v_acts + 1;
  end loop;
  insert into comms.activity (entity, entity_id, type_id, summary, due_on, owner_id, company_id)
  select 'sales.sales_order', o.id, (select id from comms.activity_type where code = 'call'), 'Follow up on quotation', current_date + (o.id % 9)::int - 3, o.owner_id, p_company
    from sales.sales_order o where o.company_id = p_company and o.state = 'sent' and o.owner_id is not null;
  insert into comms.activity (entity, entity_id, type_id, summary, note, due_on, owner_id, company_id)
  select 'accounting.journal_entry', m.id, (select id from comms.activity_type where code = 'email'), 'Payment reminder', 'Second reminder if no answer within a week.', current_date + (m.id % 5)::int - 1, u_alex, p_company
    from accounting.journal_entry m where m.company_id = p_company and m.type = 'customer_invoice' and m.state = 'posted' and m.payment_status = 'not_paid' and m.due_on < current_date order by m.id limit 6;
  insert into comms.activity (entity, entity_id, type_id, summary, due_on, owner_id, company_id)
  select 'hr.contract', ct.id, (select id from comms.activity_type where code = 'meeting'), 'Discuss contract renewal', upper(ct.valid) - 60, u_hana, p_company from hr.contract ct where ct.company_id = p_company and ct.state = 'running' and upper(ct.valid) is not null;
  insert into comms.activity (entity, entity_id, type_id, summary, due_on, owner_id, company_id)
  select 'hr.applicant', a.id, (select id from comms.activity_type where code = 'meeting'), 'Second interview', current_date + (a.id % 6)::int + 1, u_hana, p_company from hr.applicant a where a.company_id = p_company and a.status = 'open' and a.id % 2 = 1;
  insert into comms.activity (entity, entity_id, type_id, summary, due_on, owner_id, company_id)
  select 'core.party', c.party_id, (select id from comms.activity_type where code = 'todo'), 'Quarterly business review', current_date + 12, u_mgr, p_company
    from demo.customers(p_company) c where c.party_id in (select g.entity_id from core.tagging g join core.tag t on t.id = g.tag_id where t.scope = 'core.party' and t.name = 'Key account') limit 3;
  insert into comms.activity (entity, entity_id, type_id, summary, due_on, owner_id, company_id)
  select 'inventory.transfer', t.id, (select id from comms.activity_type where code = 'todo'), 'Book carrier slot', current_date + 1, u_will, p_company from inventory.transfer t where t.company_id = p_company and t.state in ('ready','waiting') order by t.id limit 4;
  insert into comms.activity (entity, entity_id, type_id, summary, due_on, owner_id, company_id)
  select 'mfg.maintenance_request', m.id, (select id from comms.activity_type where code = 'todo'), 'Order the hydraulic seal kit', current_date + 1, u_will, p_company from mfg.maintenance_request m where m.company_id = p_company and m.kind = 'corrective' and m.closed_at is null limit 1;
  insert into comms.activity (entity, entity_id, type_id, summary, due_on, owner_id, company_id)
  select 'marketing.event', e.id, (select id from comms.activity_type where code = 'email'), 'Send the reminder to registered attendees', lower(e.period)::date - 2, u_mgr, p_company from marketing.event e where e.company_id = p_company and lower(e.period) > now();
  select count(*) into v_acts from comms.activity where company_id = p_company;
  perform comms.activity_done(a.id, 'Done — customer confirmed by phone.') from (select id from comms.activity where company_id = p_company and entity = 'crm.lead' and due_on < current_date order by id limit 4) a;

  -- calendar: the meetings behind some of those activities
  insert into comms.calendar_event (name, description, period, location, owner_id, entity, entity_id, company_id, reminders)
  select demo.st(p_blueprint, 'calendar.visit', 'Showroom visit') || ' – ' || c.name, demo.st(p_blueprint, 'calendar.visit_note', 'Walk through the new lounge range and the sit-stand desks.'),
         tstzrange(demo.ts(current_date + 3), demo.ts(current_date + 3) + interval '90 minutes'), demo.st(p_blueprint, 'calendar.location', 'Showroom'), u_mgr, 'core.party', c.party_id, p_company, array[interval '1 day', interval '30 minutes']
    from demo.customers(p_company) c order by c.idx limit 1 returning id into v_cal;
  insert into comms.calendar_attendee (event_id, party_id, status) select v_cal, x, 'accepted' from unnest(array[mgr_p, demo.contact_of(v_key)]) x on conflict do nothing;
  insert into comms.calendar_event (name, period, location, owner_id, company_id, rrule) values ('Weekly sales meeting', tstzrange(date_trunc('week', now()) + interval '9 hours', date_trunc('week', now()) + interval '10 hours'), 'Meeting room 1', u_mgr, p_company, 'FREQ=WEEKLY;BYDAY=MO') returning id into v_cal;
  insert into comms.calendar_attendee (event_id, party_id, status) select v_cal, party_id, 'accepted' from demo.users(p_company) where 'sales_user' = any(roles) or 'sales_manager' = any(roles) on conflict do nothing;
  insert into comms.calendar_event (name, description, period, video_url, owner_id, entity, entity_id, company_id)
  select 'Interview – ' || a.name, 'Second interview with the team lead.', tstzrange(demo.ts(current_date + 2), demo.ts(current_date + 2) + interval '1 hour'), 'https://meet.' || demo.slug(v_name) || '.example/' || a.id, u_hana, 'hr.applicant', a.id, p_company
    from hr.applicant a where a.company_id = p_company and a.status = 'open' order by a.id limit 1;
  return jsonb_build_object('messages', v_msgs, 'activities', v_acts, 'attachments', v_att, 'calendar_events', (select count(*) from comms.calendar_event where company_id = p_company),
                            'ratings', (select count(*) from comms.rating rt where rt.entity = 'project.task' and rt.entity_id in (select t.id from project.task t join project.project p on p.id = t.project_id where p.company_id = p_company)));
end $$;
comment on function demo.seed_chatter(bigint, jsonb) is 'Demo module: messages, notes, followers, attachments, activities, calendar events and ratings on whatever the other modules created.';

create or replace function demo.seed_crm(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  i int; l bigint; o record; c record; v_stage int; v_owner bigint; v_created date; v_rev numeric; v_tpl text; v_band text; v_extra jsonb; v_team bigint;
  v_cc text := demo.company_cc(p_company); v_n int := demo.n(p_blueprint, 'leads', 60); v_unq int; v_won int := 0; v_lost int := 0; v_conv int := 0;
  reps bigint[] := demo.user_ids_by_role(p_company, 'sales_user'); mgr bigint := demo.sales_manager(p_company); owners bigint[];
  stages bigint[]; v_sector text := demo.bp(p_blueprint, 'sector', 'wholesale'); v_custs int;
  tpl text[] := array['%s ergonomic workstations','Office move – %s desks','Laptop fleet renewal (%s units)','Meeting rooms AV upgrade (%s rooms)',
                      'Coffee service contract (%s sites)','Hybrid-work home office kits (%s staff)','Acoustic treatment open space (%s m²)',
                      'Pantry equipment refresh (%s floors)','Lockers for hot-desking (%s units)','Network upgrade – %s access points',
                      'Showroom furniture (%s pieces)','Monitor upgrade (%s screens)'];
  prospects text[][] := array[['Spa Thermal Resorts','Nadia Collignon','Operations Manager','BE'], ['Brabant Notarissen','Geert Van Aken','Office Manager','BE'],
                              ['Wallonie Énergie Verte','Sébastien Hardy','Facility Manager','BE'], ['Leuven Startup Hub','Ines Claeys','Community Manager','BE'],
                              ['Alsace Vins Distribution','Marc Kieffer','Directeur','FR'], ['Kensington Legal LLP','Rebecca Lowe','Practice Manager','GB'],
                              ['Rheinland Versicherungen','Stefan Krause','Leiter Einkauf','DE'], ['Antwerp Port Pilots','Karel Segers','Admin Coordinator','BE'],
                              ['Gent Coworking Collective','Hanne Baert','Founder','BE'], ['Zuid Dental Clinics','Femke Smits','Practice Owner','NL'],
                              ['Namur Université Populaire','Agnès Mathieu','Responsable Achats','BE'], ['Midlands Housing Trust','Paul Henderson','Facilities Lead','GB']];
  comps text[] := array['Steelcase','Bruynzeel','Vepa','Lyreco','Local dealer','In-house purchasing'];
begin
  if p_blueprint ? 'products' then
    tpl := array['%s units for the new site', 'Framework agreement (%s months)', 'Renewal – %s items', 'Pilot order (%s pieces)', 'Expansion project (%s units)', 'Replacement programme (%s units)'];
  end if;
  perform demo.lookup('crm.lost_reason', x.code, x.name, x.seq) from (values ('too_expensive','Too expensive',10), ('competitor','Went with a competitor',20), ('no_budget','No budget this year',30), ('timing','Project postponed',40)) x(code, name, seq);
  perform demo.lookup('marketing.source', x.code, x.name, x.seq) from (values ('website','Website',10), ('referral','Referral',20), ('trade_fair','Trade fair',30), ('linkedin','LinkedIn',40), ('cold_call','Cold call',50), ('newsletter','Newsletter',60)) x(code, name, seq);
  perform demo.lookup('marketing.medium', x.code, x.name, x.seq) from (values ('email','E-mail',10), ('phone','Phone',20), ('event','Event',30), ('organic','Organic search',40), ('social','Social media',50), ('banner','Banner',60)) x(code, name, seq);
  stages := array[demo.stage('crm.lead','New',1), demo.stage('crm.lead','Qualified',2), demo.stage('crm.lead','Proposition',3), demo.stage('crm.lead','Negotiation',4), demo.stage('crm.lead','Won',5,true,true,true)];
  perform demo.tag('crm.lead', x.name, x.color) from (values ('Hot',1), ('Tender',2), ('Referral',3), ('Upsell',4), ('Trade fair',5), ('Hybrid work',6)) x(name, color);
  perform demo.custom_field('crm.lead','budget_band','Budget band','select','["< 10k","10k–50k","50k–250k","> 250k"]','Budget announced by the prospect.');
  perform demo.custom_field('crm.lead','competitor','Main competitor','text',null,null);

  insert into crm.team (name, company_id, owner_id, uses_leads, invoiced_target, sequence)
  values (demo.bp(p_blueprint, 'team', case v_cc when 'BE' then 'Benelux & Germany' when 'FR' then 'France' when 'GB' then 'United Kingdom' else 'Sales' end), p_company, mgr, true,
          case when demo.bp(p_blueprint, 'scale') = 'small' then 60000 else 180000 end, (select count(*) + 1 from crm.team)) returning id into v_team;
  insert into crm.team_member (team_id, user_id, assignment_max) select v_team, u, case when u = mgr then 10 else 30 end from unnest(reps || mgr) u on conflict do nothing;
  owners := case when cardinality(reps) > 0 then reps || mgr else array[mgr] end;
  v_unq := greatest(2, round(v_n * 0.2));
  select count(*) into v_custs from demo.customers(p_company);

  for i in 1..v_n loop
    v_created := current_date - greatest(0, round(365.0 * (v_n - i) / v_n)::int - demo.rint(0, 5));
    v_owner := owners[1 + (i % cardinality(owners))];
    v_band := demo.pick(array['< 10k','10k–50k','10k–50k','50k–250k','> 250k']);
    v_rev := case v_band when '< 10k' then demo.rint(30, 95) * 100 when '10k–50k' then demo.rint(12, 48) * 1000 when '50k–250k' then demo.rint(55, 240) * 1000 else demo.rint(260, 420) * 1000 end;
    v_tpl := format(demo.pick(tpl), demo.rint(4, 60));
    v_extra := case when i % 4 <> 0 then jsonb_build_object('budget_band', v_band) else '{}' end;
    if i % 5 = 0 then v_extra := v_extra || jsonb_build_object('competitor', demo.pick(comps)); end if;
    if i <= v_unq then
      -- unqualified leads from the website / fairs, no party yet
      insert into crm.lead (name, type, owner_id, team_id, stage_id, contact_name, company_name, job_title, email, phone, country_id, description,
                            expected_revenue, probability, source, medium, priority, company_id, extra)
      values (prospects[1 + (i - 1) % 12][1] || case when i > 12 then ' (' || i || ')' else '' end || ': ' || v_tpl, 'lead', case when i % 4 = 0 then null else v_owner end, v_team, stages[1],
              prospects[1 + (i - 1) % 12][2], prospects[1 + (i - 1) % 12][1], prospects[1 + (i - 1) % 12][3],
              demo.email_local(split_part(prospects[1 + (i - 1) % 12][2], ' ', 1)) || i || '@' || demo.slug(prospects[1 + (i - 1) % 12][1]) || '.example',
              null, (select id from core.country where code = prospects[1 + (i - 1) % 12][4]),
              'Filled in the contact form: ' || lower(v_tpl) || '. Wants a call back next week.', v_rev, 10,
              demo.pick(array['website','trade_fair','linkedin','newsletter']), 'organic', demo.rint(0, 2), p_company, v_extra)
      returning id into l;
      perform demo.dated('crm.lead', l, v_created);
      -- two of them were qualified: the prospect became a customer
      if i in (2, 5) then perform crm.lead_convert(l, null, v_owner, v_team); v_conv := v_conv + 1;
        update core.party set company_id = p_company where company_id is null and not demo.shared(p_blueprint) and created_at >= transaction_timestamp() and id in (select party_id from crm.lead where id = l union select parent_id from core.party where id = (select party_id from crm.lead where id = l));
      end if;
      continue;
    end if;
    select o2.party_id, o2.name, o2.cc into o from demo.customers(p_company) o2 order by md5(i::text || o2.name) limit 1;
    if i % 13 = 1 then select party_id, name, cc into o from demo.customers(p_company) order by idx limit 1; end if;  -- the key account comes back often
    select id, name, email, phone, job_title into c from core.party where parent_id = o.party_id and kind = 'person' order by id limit 1;
    v_stage := case when i > v_n - 8 then 1 + (i % 4) when i % 6 = 0 then 5 when i % 7 = 0 then 0 else 1 + (i % 4) end;
    insert into crm.lead (name, type, owner_id, team_id, stage_id, party_id, contact_name, company_name, job_title, email, phone, country_id,
                          expected_revenue, probability, deadline_on, opened_at, converted_at, source, medium, priority, company_id, extra, description)
    values (o.name || ': ' || v_tpl, 'opportunity', v_owner, v_team, stages[greatest(1, least(v_stage, 4))], o.party_id, coalesce(c.name, o.name), o.name, c.job_title, c.email, c.phone,
            (select id from core.country where code = o.cc), v_rev,
            case greatest(1, least(v_stage, 4)) when 1 then 10 when 2 then 30 when 3 then 50 else 70 end,
            v_created + demo.rint(30, 120), demo.ts(v_created), demo.ts(v_created + 2),
            demo.pick(array['referral','website','trade_fair','linkedin','cold_call']), demo.pick(array['email','phone','event','organic']),
            demo.rint(0, 3), p_company, v_extra,
            'Contact: ' || coalesce(c.name, o.name) || '. ' || demo.pick(demo.stl(p_blueprint, 'crm.lead_notes', array['Decision expected after the board meeting.','Budget approved, comparing three suppliers.',
              'Needs delivery before the office move.','Asked for samples and a showroom visit.','Framework agreement possible if pilot succeeds.'])))
    returning id into l;
    perform demo.dated('crm.lead', l, v_created);
    if v_stage = 5 then perform crm.lead_won(l); v_won := v_won + 1;
    elsif v_stage = 0 then perform crm.lead_lost(l, demo.pick(array['too_expensive','competitor','no_budget','timing']), null); v_lost := v_lost + 1;
    end if;
  end loop;
  -- junk submissions, already in the trash
  insert into crm.lead (name, type, owner_id, team_id, stage_id, contact_name, company_name, email, expected_revenue, company_id, source, description)
  select 'Duplicate web form: ' || x, 'lead', null, v_team, stages[1], 'Unknown', x, null, 0, p_company, 'website', 'Spam / duplicate submission.' from unnest(array['Test Company','asdf']) x;
  update crm.lead set deleted_at = now() - interval '3 days' where company_id = p_company and name like 'Duplicate web form:%';
  insert into core.tagging (tag_id, entity, entity_id)
  select t.id, 'crm.lead', l.id from crm.lead l join core.tag t on t.scope = 'crm.lead' and t.name = (array['Hot','Tender','Referral','Upsell','Trade fair','Hybrid work'])[1 + (l.id % 6)::int]
   where l.company_id = p_company and l.id % 3 <> 0 on conflict do nothing;
  insert into core.tagging (tag_id, entity, entity_id)
  select (select id from core.tag where scope = 'crm.lead' and name = 'Hot'), 'crm.lead', id from crm.lead where company_id = p_company and expected_revenue > 200000 on conflict do nothing;
  return jsonb_build_object('teams', 1, 'leads', v_unq, 'opportunities', v_n - v_unq, 'won', v_won, 'lost', v_lost, 'converted', v_conv, 'trashed', 2);
end $$;
comment on function demo.seed_crm(bigint, jsonb) is 'Demo module: sales team, leads and opportunities (won, lost, open), two qualified leads, junk in the trash, tags and custom fields.';

create or replace function demo.seed_hr_ops(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  emps bigint[] := demo.employees(p_company); e bigint; i int; lt_pto bigint; lt_sick bigint; lt_unpaid bigint; lt_comp bigint; lv bigint; d date; v_tz text; v_cal numeric;
  v_hana bigint := coalesce(demo.user_by_role(p_company, 'hr_officer'), demo.admin(p_company)); v_mgr bigint := demo.sales_manager(p_company);
  v_ccy bigint; v_tax bigint; ex bigint; je bigint; v_bnk bigint := demo.journal(p_company, 'BNK'); r record; v_job bigint; v_job2 bigint; app bigint; v_stage bigint[]; v_hired bigint;
  v_leaves int := 0; v_att int := 0; v_exp int := 0; v_apps int := 0; v_cc text := demo.company_cc(p_company); v_dom text; veh bigint; v_will bigint;
begin
  if cardinality(emps) = 0 then return jsonb_build_object('leaves', 0); end if;
  select currency_id into v_ccy from core.company where id = p_company;
  v_tax := accounting.setting_id(p_company, 'default_purchase_tax_id');
  select tz into v_tz from hr.employee where id = emps[1];
  v_dom := demo.slug((select name from core.company where id = p_company)) || '.example';
  -- leave types and this year's entitlements
  insert into hr.leave_type (company_id, name, kind, requires_allocation, approval, color, sequence) values (p_company, 'Paid time off', 'paid', true, 'manager', 4, 10) returning id into lt_pto;
  insert into hr.leave_type (company_id, name, kind, requires_allocation, approval, color, sequence) values (p_company, 'Sick leave', 'sick', false, 'hr', 1, 20) returning id into lt_sick;
  insert into hr.leave_type (company_id, name, kind, requires_allocation, approval, color, sequence) values (p_company, 'Unpaid leave', 'unpaid', false, 'both', 7, 30) returning id into lt_unpaid;
  insert into hr.leave_type (company_id, name, kind, requires_allocation, approval, color, sequence) values (p_company, 'Compensatory days', 'compensatory', true, 'manager', 9, 40) returning id into lt_comp;
  insert into hr.accrual_plan (name, leave_type_id, levels) values ('Statutory accrual – ' || (select name from core.company where id = p_company), lt_pto, '[{"after_months": 0, "amount": 1.67, "unit": "day", "frequency": "monthly", "cap": 20}]');
  insert into hr.leave_allocation (employee_id, leave_type_id, days, note) select unnest(emps), lt_pto, 20, 'Statutory entitlement';
  insert into hr.leave_allocation (employee_id, leave_type_id, days, note)
  select e.id, lt_comp, 2, 'Overtime during the stock count' from hr.employee e join hr.department dp on dp.id = e.department_id where e.id = any(emps) and dp.name in ('Operations','UK Sales & Operations','General');
  -- requests: a week off last summer, a sick day, pending requests, one refused
  for i in 1 .. cardinality(emps) loop
    e := emps[i];
    continue when i % 3 = 0;
    d := current_date - 120 - (i * 9) % 90; d := d - extract(isodow from d)::int + 1;   -- a Monday
    insert into hr.leave (employee_id, leave_type_id, period, reason) values (e, lt_pto, tstzrange(d::timestamp at time zone v_tz, (d + 5)::timestamp at time zone v_tz), 'Holiday') returning id into lv;
    perform hr.leave_approve(lv); perform demo.dated('hr.leave', lv, (d - 30)::date); v_leaves := v_leaves + 1;
    if i % 4 = 1 then
      d := current_date - 20 - (i * 5) % 40; d := d - extract(isodow from d)::int + 2;  -- a Tuesday
      insert into hr.leave (employee_id, leave_type_id, period, reason) values (e, lt_sick, tstzrange(d::timestamp at time zone v_tz, (d + 2)::timestamp at time zone v_tz), 'Flu') returning id into lv;
      perform hr.leave_approve(lv); perform demo.dated('hr.leave', lv, d); v_leaves := v_leaves + 1;
    end if;
    if i % 5 = 2 then
      d := current_date + 14 + (i * 3) % 40; d := d - extract(isodow from d)::int + 1;
      insert into hr.leave (employee_id, leave_type_id, period, reason) values (e, lt_pto, tstzrange(d::timestamp at time zone v_tz, (d + 3)::timestamp at time zone v_tz), 'Long weekend') returning id into lv;
      perform demo.dated('hr.leave', lv, (current_date - 2)::date); v_leaves := v_leaves + 1;
    end if;
  end loop;
  d := current_date + 60; d := d - extract(isodow from d)::int + 1;
  insert into hr.leave (employee_id, leave_type_id, period, reason) values (emps[1], lt_unpaid, tstzrange(d::timestamp at time zone v_tz, (d + 10)::timestamp at time zone v_tz), 'Sabbatical') returning id into lv;
  perform hr.leave_refuse(lv, 'Peak season: please move it to the autumn.'); v_leaves := v_leaves + 1;

  -- attendance of the office team over the last two weeks, plus whoever is clocked in right now
  for i in 1 .. least(5, cardinality(emps)) loop
    e := emps[i];
    insert into hr.attendance (employee_id, checked_in_at, checked_out_at, check_in_method, check_out_method, overtime_hours)
    select e, (dd::timestamp + make_interval(hours => 8, mins => 20 + demo.rint(0, 40))) at time zone v_tz, (dd::timestamp + make_interval(hours => 16, mins => 40 + demo.rint(0, 70))) at time zone v_tz,
           'kiosk', 'kiosk', case when dd = current_date - 7 then 1.25 else 0 end
      from generate_series(current_date - 14, current_date - 1, '1 day') dd where extract(isodow from dd) < 6;
    v_att := v_att + 10;
  end loop;
  perform hr.attendance_toggle(emps[2], 'kiosk');
  update hr.attendance set overtime_status = 'approved' where employee_id = any(emps) and overtime_hours > 0;

  -- expense claims in every state; two reimbursed through the bank
  for r in select * from (values
      ('Train ticket to the client site', 42.50, true, 'paid', 1, 25), ('Hotel – trade fair', 189.00, true, 'paid', 2, 40), ('Client lunch', 86.40, true, 'posted', 3, 12),
      ('Taxi from the airport', 54.00, false, 'posted', 4, 9), ('Parking – city centre', 12.00, false, 'approved', 5, 6), ('Office supplies for the stand', 63.20, true, 'submitted', 1, 4),
      ('Conference ticket', 350.00, true, 'submitted', 2, 3), ('Mileage – client visits', 97.60, false, 'draft', 3, 1), ('Personal subscription', 29.99, false, 'refused', 4, 30)) x(name, total, taxed, state, emp, ago) loop
    e := emps[1 + (r.emp - 1) % cardinality(emps)];
    insert into hr.expense (company_id, employee_id, name, date, total, currency_id, tax_ids, paid_by, note)
    values (p_company, e, r.name, current_date - r.ago, r.total, v_ccy, case when r.taxed and v_tax is not null then array[v_tax] else '{}' end, 'employee',
            case when r.state = 'refused' then 'Not a business expense.' end) returning id into ex;
    v_exp := v_exp + 1;
    continue when r.state = 'draft';
    perform hr.expense_submit(ex);
    continue when r.state = 'submitted';
    if r.state = 'refused' then perform hr.expense_refuse(ex, 'Personal subscriptions are not reimbursed.'); continue; end if;
    perform hr.expense_approve(ex);
    continue when r.state = 'approved';
    je := hr.expense_post(ex); perform demo.dated('accounting.journal_entry', je, (current_date - r.ago)::date);
    if r.state = 'paid' then perform demo.dated('accounting.payment', accounting.register_payment(array[je], v_bnk, null, (current_date - r.ago + 7)::date), (current_date - r.ago + 7)::date); end if;
  end loop;

  -- recruitment: two openings, a pipeline of applicants, one hired, one refused
  v_stage := array[demo.stage('hr.applicant', 'New', 1), demo.stage('hr.applicant', 'Initial qualification', 2), demo.stage('hr.applicant', 'First interview', 3),
                   demo.stage('hr.applicant', 'Second interview', 4), demo.stage('hr.applicant', 'Contract proposal', 5), demo.stage('hr.applicant', 'Hired', 6, true, true, true)];
  perform demo.lookup('hr.refuse_reason', 'no_fit', 'Does not fit the job requirements', 10); perform demo.lookup('hr.refuse_reason', 'salary', 'Salary expectations too high', 20);
  perform demo.lookup('hr.refuse_reason', 'withdrawn', 'Candidate withdrew', 30);
  perform demo.lookup('hr.degree', 'bachelor', 'Bachelor', 10); perform demo.lookup('hr.degree', 'master', 'Master', 20); perform demo.lookup('hr.degree', 'secondary', 'Secondary school', 30);
  select id into v_job from hr.job where company_id = p_company order by (name ilike '%account%') desc, (name ilike '%sales%') desc, id limit 1;
  select id into v_job2 from hr.job where company_id = p_company and id <> v_job order by (name ilike '%warehouse%') desc, (name ilike '%technician%') desc, id limit 1;
  update hr.job set is_recruiting = true, openings = 1, is_published = true, owner_id = v_hana, contract_kind = 'permanent',
         description = demo.st(p_blueprint, 'recruiting.description', 'You grow a portfolio of accounts in the region and work closely with the project team on fit-out projects.'),
         requirements = 'Three years of B2B sales experience; Dutch, French and English.' where id = v_job;
  update hr.job set is_recruiting = true, openings = 2, is_published = true, owner_id = v_hana, contract_kind = 'permanent',
         description = 'Receiving, picking and preparing customer deliveries in a growing team.', requirements = 'Forklift licence an asset.' where id = v_job2;
  for r in select * from (values
      ('Lotte Vandenbroucke', 'lotte.vandenbroucke@mail.example', 1, 2, 'linkedin', 4300, 4100, 'master', 'hired'),
      ('Yassine El Amrani',   'yassine.elamrani@mail.example',   1, 4, 'website',  4500, null, 'bachelor', 'open'),
      ('Fien Declercq',       'fien.declercq@mail.example',      1, 3, 'referral', 4000, null, 'bachelor', 'open'),
      ('Maxim Verbeke',       'maxim.verbeke@mail.example',      1, 1, 'website',  3900, null, 'bachelor', 'open'),
      ('Oumar Diallo',        'oumar.diallo@mail.example',       2, 3, 'website',  2900, null, 'secondary', 'open'),
      ('Kasper Nilsson',      'kasper.nilsson@mail.example',     2, 2, 'trade_fair', 3000, null, 'secondary', 'open'),
      ('Rania Haddad',        'rania.haddad@mail.example',       2, 1, 'website',  2800, null, 'secondary', 'open'),
      ('Bram Ceulemans',      'bram.ceulemans@mail.example',     1, 2, 'linkedin', 5200, null, 'master', 'refused')) x(name, email, job, stage, source, expected, proposed, degree, outcome) loop
    insert into hr.applicant (company_id, job_id, name, email, phone, stage_id, owner_id, interviewer_ids, department_id, priority, salary_expected, salary_proposed, available_on, degree, source, medium, summary)
    values (p_company, case r.job when 1 then v_job else v_job2 end, r.name, r.email, demo.phone(v_cc), v_stage[r.stage], v_hana, array[v_hana, v_mgr],
            (select department_id from hr.job where id = case r.job when 1 then v_job else v_job2 end), case when r.stage >= 3 then 2 else demo.rint(0, 1) end, r.expected, r.proposed,
            current_date + 30 + demo.rint(0, 60), r.degree, r.source, case r.source when 'website' then 'organic' when 'trade_fair' then 'event' else 'social' end,
            demo.pick(array['Strong first impression, structured answers.', 'Relevant experience in a similar role; checking references.', 'Applied through the careers page; CV attached.']))
    returning id into app;
    perform demo.dated('hr.applicant', app, (current_date - 60 + r.stage * 9)::date);
    v_apps := v_apps + 1;
    if r.outcome = 'hired' then
      v_hired := hr.applicant_hire(app, (current_date + 20)::date, r.proposed);
      update hr.employee set calendar_id = (select calendar_id from hr.employee where id = emps[1]), tz = v_tz, hourly_cost = round(r.proposed / 80, 0), work_email = demo.email_local(r.name) || '@' || v_dom,
             manager_id = (select manager_id from hr.employee where job_id = v_job and id = any(emps) limit 1) where id = v_hired;
    elsif r.outcome = 'refused' then
      perform hr.applicant_refuse(app, 'salary');
    end if;
  end loop;
  insert into hr.person_skill (applicant_id, skill_id, progress)
  select a.id, s.id, 75 from hr.applicant a join hr.skill s on s.name in ('English','Spreadsheets') where a.company_id = p_company and a.status = 'open' and a.id % 2 = 0;

  -- fleet
  perform demo.lookup('hr.vehicle_state', 'new_request', 'New request', 10); perform demo.lookup('hr.vehicle_state', 'registered', 'Registered', 20); perform demo.lookup('hr.vehicle_state', 'downgraded', 'Downgraded', 30);
  perform demo.lookup('hr.service_type', 'maintenance', 'Maintenance', 10); perform demo.lookup('hr.service_type', 'tyres', 'Tyres', 20);
  v_will := coalesce(demo.user_by_role(p_company, 'inventory_user'), demo.admin(p_company));
  insert into hr.vehicle (company_id, name, license_plate, brand, model, model_year, category, driver_id, owner_id, state, acquired_on, odometer, fuel_type, transmission, co2, seats, catalog_value)
  values (p_company, 'Ford Transit – installation team', case v_cc when 'BE' then '2-ABC-' || lpad((p_company % 1000)::text, 3, '0') when 'FR' then 'GH-' || lpad((p_company % 1000)::text, 3, '0') || '-KL' when 'GB' then 'BD' || lpad((p_company % 100)::text, 2, '0') || ' WXY' else 'VAN-' || p_company end,
          'Ford', 'Transit L2H2', extract(year from current_date)::int - 3, 'Van', demo.user_party(v_will), v_will, 'registered', current_date - 150, 48210, 'diesel', 'manual', 186, 3, 28500) returning id into veh;
  insert into hr.vehicle_log (vehicle_id, kind, date, odometer, name, state) values (veh, 'odometer', current_date - 150, 41600, 'Acquisition reading', 'done'), (veh, 'odometer', current_date - 10, 48210, 'Monthly reading', 'done');
  insert into hr.vehicle_log (vehicle_id, kind, date, service_type, name, amount, vendor_id, state) values (veh, 'service', current_date - 35, 'maintenance', 'Oil and filters', 312.40, (select party_id from demo.suppliers(p_company) order by idx limit 1), 'done');
  insert into hr.vehicle_log (vehicle_id, kind, period, name, recurring_amount, recurring_frequency, state) values (veh, 'contract', daterange(current_date - 150, current_date + 215), 'Fleet insurance', 89.90, 'monthly', 'running');
  insert into hr.vehicle_log (vehicle_id, kind, date, driver_id, name, state) values (veh, 'assignment', current_date - 150, demo.user_party(v_will), 'Assigned to the warehouse lead', 'done');
  insert into hr.vehicle (company_id, name, license_plate, brand, model, model_year, category, driver_id, owner_id, state, acquired_on, odometer, fuel_type, transmission, co2, seats, catalog_value)
  values (p_company, 'Company car – sales', case v_cc when 'BE' then '1-XYZ-' || lpad((p_company % 1000)::text, 3, '0') when 'FR' then 'FZ-' || lpad((p_company % 1000)::text, 3, '0') || '-MN' when 'GB' then 'LC' || lpad((p_company % 100)::text, 2, '0') || ' QRS' else 'CAR-' || p_company end,
          'Volvo', 'XC40 Recharge', extract(year from current_date)::int - 1, 'SUV', demo.user_party(v_mgr), v_hana, 'registered', current_date - 300, 21400, 'electric', 'automatic', 0, 5, 52900);
  return jsonb_build_object('leave_types', 4, 'allocations', (select count(*) from hr.leave_allocation where employee_id = any(emps)), 'leaves', v_leaves, 'attendances', v_att + 1,
                            'expenses', v_exp, 'applicants', v_apps, 'hired', v_hired is not null, 'vehicles', 2);
end $$;
comment on function demo.seed_hr_ops(bigint, jsonb) is 'Demo module: time-off types, allocations and requests, attendance, expenses through reimbursement, recruitment with a hire and a refusal, vehicles.';

create or replace function demo.seed_inventory(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  w inventory.warehouse; v record; q int; v_div numeric := coalesce((p_blueprint -> 'counts' ->> 'stock_divisor')::numeric, 1); v_city text; v_name text; v_code text;
  v_shelf_a bigint; v_shelf_b bigint; v_input bigint; t bigint; m bigint; m2 bigint; t2 bigint; ret bigint; v_cust bigint; v_sup bigint; v_will bigint := demo.user_by_role(p_company, 'inventory_user');
  v_int bigint; v_out bigint; v_in bigint; goods bigint[]; cheap bigint[]; v_movements int := 0; v_counts int := 0; i int; v_rfq int; v_dlv bigint;
begin
  select p.city into v_city from core.company c join core.party p on p.id = c.party_id where c.id = p_company;
  v_name := demo.bp(p_blueprint, 'warehouse.name', coalesce(v_city, (select name from core.company where id = p_company)) || ' Warehouse');
  v_code := demo.bp(p_blueprint, 'warehouse.code', upper(left(demo.slug(coalesce(v_city, (select name from core.company where id = p_company))), 3)));
  insert into inventory.warehouse (company_id, name, code, party_id) values (p_company, v_name, v_code, (select party_id from core.company where id = p_company)) returning id into v_shelf_a;
  select * into w from inventory.warehouse where id = v_shelf_a;   -- re-read: the setup trigger filled the locations in
  select id into v_int from inventory.transfer_type where warehouse_id = w.id and code = 'internal';
  select id into v_out from inventory.transfer_type where warehouse_id = w.id and code = 'outgoing';
  select id into v_in from inventory.transfer_type where warehouse_id = w.id and code = 'incoming';
  insert into inventory.location (name, kind, parent_id, company_id, warehouse_id) values ('Shelf A', 'internal', w.stock_location_id, p_company, w.id) returning id into v_shelf_a;
  insert into inventory.location (name, kind, parent_id, company_id, warehouse_id) values ('Shelf B', 'internal', w.stock_location_id, p_company, w.id) returning id into v_shelf_b;
  insert into inventory.location (name, kind, parent_id, company_id, warehouse_id) values ('Input', 'internal', w.root_location_id, p_company, w.id) returning id into v_input;
  update inventory.warehouse set input_location_id = v_input where id = w.id;
  insert into inventory.package_type (name, length, width, height, max_weight) values ('Euro pallet', 120, 80, 150, 1000), ('Carton box', 60, 40, 40, 25)
   on conflict do nothing;

  -- opening stock, counted a year ago
  for v in select va.id, pr.sales_price from demo.products(p_company) pr join catalog.variant va on va.product_id = pr.id and va.active where pr.is_stocked order by va.id loop
    q := case when v.sales_price > 1000 then demo.rint(8, 20) when v.sales_price > 300 then demo.rint(25, 60) when v.sales_price > 50 then demo.rint(60, 150) else demo.rint(200, 500) end;
    q := greatest(4, round(q / v_div));
    m := inventory.adjust(v.id, w.stock_location_id, q, null, 'Opening inventory');
    perform demo.dated('inventory.movement', m, (current_date - 366)::date);
    v_movements := v_movements + 1;
  end loop;
  goods := (select coalesce(array_agg(va.id order by va.id), '{}') from demo.products(p_company) pr join catalog.variant va on va.product_id = pr.id and va.active where pr.is_stocked);
  cheap := (select array_agg(va.id order by pr.sales_price) from demo.products(p_company) pr join catalog.variant va on va.product_id = pr.id and va.active where pr.is_stocked and pr.sales_price < 100);
  if cardinality(goods) = 0 then return jsonb_build_object('warehouse', w.code, 'movements', 0); end if;

  -- small items are kept on shelves: an internal transfer puts them away
  insert into inventory.transfer (company_id, transfer_type_id, source_location_id, dest_location_id, origin, owner_id, state)
  values (p_company, v_int, w.stock_location_id, v_shelf_a, 'Put-away of small items', v_will, 'draft') returning id into t;
  cheap := coalesce(cheap, goods);
  for i in 1 .. least(4, cardinality(cheap)) loop
    insert into inventory.movement (company_id, transfer_id, variant_id, unit_id, demand_qty, source_location_id, dest_location_id, origin)
    select p_company, t, va.id, pr.unit_id, 20, w.stock_location_id, v_shelf_a, 'Put-away of small items'
      from catalog.variant va join catalog.product pr on pr.id = va.product_id where va.id = cheap[i];
  end loop;
  perform inventory.transfer_confirm(t); perform inventory.transfer_validate(t);
  perform demo.dated('inventory.transfer', t, (current_date - 300)::date);

  insert into inventory.putaway_rule (company_id, in_location_id, out_location_id, category_id, sequence)
  select p_company, w.stock_location_id, v_shelf_a, pr.category_id, 10 from catalog.variant va join catalog.product pr on pr.id = va.product_id where va.id = cheap[1] and pr.category_id is not null;
  -- cycle counts: a few differences found, a few counts still due
  for i in 1 .. least(5, cardinality(goods)) loop
    m := inventory.adjust(goods[1 + (i * 7) % cardinality(goods)], w.stock_location_id,
                          greatest(0, coalesce((select sum(quantity) from inventory.stock_level where variant_id = goods[1 + (i * 7) % cardinality(goods)] and location_id = w.stock_location_id), 0) + demo.rint(-3, 3)),
                          null, 'Cycle count');
    if m is not null then perform demo.dated('inventory.movement', m, (current_date - 200 + i * 30)::date); v_counts := v_counts + 1; end if;
  end loop;
  update inventory.stock_level set count_due_on = current_date + (id % 10)::int, count_user_id = v_will
   where location_id = w.stock_location_id and id in (select id from inventory.stock_level where location_id = w.stock_location_id order by id limit 6);
  update inventory.location set count_frequency_days = 90, last_counted_on = current_date - 45 where id = w.stock_location_id;

  -- damaged goods scrapped
  perform demo.lookup('inventory.scrap_reason', 'damaged', 'Damaged in handling', 10); perform demo.lookup('inventory.scrap_reason', 'expired', 'Expired', 20);
  m := inventory.scrap(goods[1 + cardinality(goods) / 2], 2, w.stock_location_id, null, 'Damaged in handling');
  perform demo.dated('inventory.movement', m, (current_date - 95)::date);
  m := inventory.scrap(goods[1], 1, w.stock_location_id, null, 'Damaged in handling');
  perform demo.dated('inventory.movement', m, (current_date - 40)::date);

  -- samples sent to a customer and returned
  select party_id into v_cust from demo.customers(p_company) order by idx limit 1;
  select party_id into v_sup from demo.suppliers(p_company) order by idx limit 1;
  insert into inventory.transfer (company_id, transfer_type_id, party_id, source_location_id, dest_location_id, origin, owner_id, state)
  values (p_company, v_out, v_cust, w.stock_location_id, inventory.virtual_location('customer', p_company), demo.st(p_blueprint, 'inventory.loan', 'Showroom samples on loan'), v_will, 'draft') returning id into t;
  insert into inventory.movement (company_id, transfer_id, variant_id, unit_id, demand_qty, source_location_id, dest_location_id, origin, party_id)
  select p_company, t, va.id, pr.unit_id, 2, w.stock_location_id, inventory.virtual_location('customer', p_company), demo.st(p_blueprint, 'inventory.loan', 'Showroom samples on loan'), v_cust
    from catalog.variant va join catalog.product pr on pr.id = va.product_id where va.id = goods[2];
  perform inventory.transfer_confirm(t); perform inventory.transfer_validate(t);
  perform demo.dated('inventory.transfer', t, (current_date - 130)::date);
  ret := inventory.transfer_return(t);
  perform inventory.transfer_validate(ret);
  perform demo.dated('inventory.transfer', ret, (current_date - 116)::date);

  -- a two-step receipt: goods arrive in Input, then move to Stock once checked (chained movements)
  insert into inventory.transfer (company_id, transfer_type_id, party_id, source_location_id, dest_location_id, origin, owner_id, state)
  values (p_company, v_in, v_sup, inventory.virtual_location('supplier', p_company), v_input, 'Direct delivery, quality check', v_will, 'draft') returning id into t;
  insert into inventory.transfer (company_id, transfer_type_id, source_location_id, dest_location_id, origin, owner_id, state)
  values (p_company, v_int, v_input, w.stock_location_id, 'Direct delivery, quality check', v_will, 'draft') returning id into t2;
  insert into inventory.movement (company_id, transfer_id, variant_id, unit_id, demand_qty, source_location_id, dest_location_id, origin, party_id, unit_cost)
  select p_company, t, va.id, pr.unit_id, 12, inventory.virtual_location('supplier', p_company), v_input, 'Direct delivery, quality check', v_sup, va.cost
    from catalog.variant va join catalog.product pr on pr.id = va.product_id where va.id = goods[3] returning id into m;
  insert into inventory.movement (company_id, transfer_id, variant_id, unit_id, demand_qty, source_location_id, dest_location_id, origin)
  select p_company, t2, va.id, pr.unit_id, 12, v_input, w.stock_location_id, 'Direct delivery, quality check'
    from catalog.variant va join catalog.product pr on pr.id = va.product_id where va.id = goods[3] returning id into m2;
  insert into inventory.movement_link (from_movement_id, to_movement_id) values (m, m2);
  perform inventory.transfer_confirm(t); perform inventory.transfer_confirm(t2);   -- the second step waits for the first
  perform inventory.transfer_validate(t);                                            -- ... and becomes ready when it is done
  perform inventory.transfer_validate(t2);
  perform demo.dated('inventory.transfer', t, (current_date - 62)::date); perform demo.dated('inventory.transfer', t2, (current_date - 61)::date);

  -- min/max rules; the expensive item is below its minimum, so the scheduler drafts an RFQ
  insert into inventory.reorder_rule (company_id, variant_id, warehouse_id, location_id, min_qty, max_qty, multiple)
  select p_company, va.id, w.id, w.stock_location_id, case when rn = 1 then 25 else 10 end, case when rn = 1 then 40 else 60 end, 5
    from (select va.id, row_number() over (order by pr.sales_price desc) rn from demo.products(p_company) pr join catalog.variant va on va.product_id = pr.id and va.active
           where pr.is_stocked and exists (select 1 from catalog.supplier_price sp where sp.product_id = pr.id)) va where rn in (1, 5, 9, 13);
  v_rfq := inventory.replenish(p_company);

  -- shipping methods
  select va.id into v_dlv from demo.products(p_company) pr join catalog.variant va on va.product_id = pr.id where pr.kind = 'service' order by pr.sales_price limit 1;
  insert into inventory.carrier (name, company_id, pricing, fixed_price, free_above, variant_id, is_published, sequence) values ('Standard delivery', p_company, 'fixed', 25, 500, v_dlv, true, 10);
  insert into inventory.carrier (name, company_id, pricing, variant_id, is_published, sequence, max_weight) values ('Express courier', p_company, 'rules', v_dlv, true, 20, 30) returning id into t;
  insert into inventory.carrier_rate (carrier_id, sequence, variable, max_value, base_price, factor, factor_variable) values (t, 10, 'weight', 5, 12, 0, 'weight'), (t, 20, 'weight', 30, 18, 1.5, 'weight');
  insert into inventory.carrier (name, company_id, pricing, fixed_price, is_pickup, is_published, sequence) values ('Collect at the warehouse', p_company, 'fixed', 0, true, true, 30);

  return jsonb_build_object('warehouse', w.code, 'opening_entries', v_movements, 'counts', v_counts, 'scraps', 2, 'transfers', (select count(*) from inventory.transfer where company_id = p_company),
                            'reorder_rules', 4, 'rfqs_from_rules', v_rfq, 'carriers', 3);
end $$;
comment on function demo.seed_inventory(bigint, jsonb) is 'Demo module: warehouse with opening stock and shelves, internal transfer, cycle counts, scrap, a return, a chained two-step receipt, reorder rules, carriers.';

create or replace function demo.seed_mfg(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  w inventory.warehouse := demo.warehouse(p_company); v_shared boolean := demo.shared(p_blueprint); v_cid bigint; v_unit bigint := demo.unit('Unit');
  cheap bigint[]; v_kit bigint; v_booth bigint; v_box bigint; v_frame bigint; v_kit_v bigint; v_booth_v bigint; v_box_v bigint; v_frame_v bigint;
  wc_asm bigint; wc_pack bigint; b_kit bigint; b_booth bigint; b_box bigint; op1 bigint; op2 bigint; op3 bigint; op4 bigint;
  v_plant bigint; v_line bigint; v_line2 bigint; wc_uph bigint; wc_cnc bigint; wc_edg bigint; wc_rpr bigint; sh_m bigint; sh_a bigint; eq_saw bigint; eq_lbl bigint; v_scrap bigint; v_dt int := 0; v_out int := 0; wo2 record;
  c_desk bigint; c_chair bigint; c_arm bigint; c_panel bigint; c_dock bigint; c_note bigint; c_pen bigint; c_org bigint; c_head bigint;
  mo bigint; wo record; v_back bigint; v_mos int := 0; v_ub bigint; rep bigint; eq bigint; v_will bigint := coalesce(demo.user_by_role(p_company, 'inventory_user'), demo.admin(p_company));
  v_admin bigint := demo.admin(p_company); st_new bigint; st_prog bigint; st_done bigint; st_scrap bigint; v_cust bigint; v_sup bigint; m bigint; v_cat bigint; v_sector text := demo.bp(p_blueprint, 'sector', 'wholesale');
  v_mo_names text[] := '{}';
  v_own boolean := jsonb_typeof(p_blueprint -> 'floor') = 'object';   -- a floor described for this business
  v_price numeric := coalesce((p_blueprint #>> '{floor,made,price}')::numeric, 3490); v_batch_price numeric := coalesce((p_blueprint #>> '{floor,batch,price}')::numeric, 249);
  v_made text := demo.fl(p_blueprint, 'made.name', 'Acoustic Phone Booth'); v_batch text := demo.fl(p_blueprint, 'batch.name', 'Onboarding Welcome Box');
  v_machine text := demo.fl(p_blueprint, 'machines.0', 'Panel saw'); v_printer text := demo.fl(p_blueprint, 'machines.1', 'Label printer – dock');
  v_tz text := case demo.bp(p_blueprint, 'company.country', 'BE') when 'FR' then 'Europe/Paris' when 'GB' then 'Europe/London' when 'LU' then 'Europe/Luxembourg'
                                                                  when 'NL' then 'Europe/Amsterdam' else 'Europe/Brussels' end;
begin
  if w.id is null then return jsonb_build_object('production_orders', 0); end if;
  v_cid := case when v_shared then null else p_company end;
  select party_id into v_cust from demo.customers(p_company) order by idx limit 1;
  select party_id into v_sup from demo.suppliers(p_company) order by idx limit 1;
  select array_agg(va.id order by p.sales_price) into cheap from demo.products(p_company) p join catalog.variant va on va.product_id = p.id and va.active where p.is_stocked;
  if cheap is null then return jsonb_build_object('production_orders', 0); end if;
  -- components: the Northwind items when they exist, else the cheapest goods of the catalogue
  c_desk  := coalesce(demo.variant_named(p_company, 'SitStand Electric Desk'), cheap[1]);
  c_chair := coalesce(demo.variant_named(p_company, 'ErgoFlex Office Chair'), cheap[2]);
  c_arm   := coalesce(demo.variant_named(p_company, 'Dual Monitor Arm'), cheap[3]);
  c_panel := coalesce(demo.variant_named(p_company, 'Acoustic Wall Panel 120 x 60'), cheap[1]);
  c_dock  := coalesce(demo.variant_named(p_company, 'USB-C Docking Station'), cheap[2]);
  c_note  := coalesce(demo.variant_named(p_company, 'Notebook A5 Dotted'), cheap[1]);
  c_pen   := coalesce(demo.variant_named(p_company, 'Ballpoint Pens Blue (box of 50)'), cheap[2]);
  c_org   := coalesce(demo.variant_named(p_company, 'Desk Organiser Bamboo'), cheap[3]);
  c_head  := coalesce(demo.variant_named(p_company, 'Noise-Cancelling Headset'), cheap[1]);
  select id into v_cat from catalog.category where name = 'Office Furniture' order by id limit 1;
  if v_cat is null then select id into v_cat from catalog.category where name = 'Products' order by id limit 1; end if;

  -- products made here: a kit sold as its components, a booth assembled to order, a welcome box packed in batches, a purchased frame kit
  insert into catalog.product (name, kind, is_stocked, category_id, unit_id, sales_price, sales_description, can_sell, can_purchase, is_published, company_id, extra)
  values (demo.fl(p_blueprint, 'bundle', 'Hybrid Desk Bundle'), 'goods', false, v_cat, v_unit, 1190,
          case when v_own then 'Three of our products, delivered as one set.' else 'Sit-stand desk, ergonomic chair and dual monitor arm, delivered as one bundle.' end, true, false, true, v_cid, '{"warranty_years": 5}') returning id into v_kit;
  insert into catalog.product (name, kind, is_stocked, category_id, unit_id, sales_price, sales_description, can_sell, can_purchase, is_published, weight, company_id, extra)
  values (v_made, 'goods', true, v_cat, v_unit, v_price, demo.fl(p_blueprint, 'made.description', 'Single-person acoustic booth assembled in our workshop: felt panels, ventilated frame, connected worktop.'),
          true, false, true, case when v_own then null else 95 end, v_cid, '{"warranty_years": 5, "eco_label": true}') returning id into v_booth;
  insert into catalog.product (name, kind, is_stocked, category_id, unit_id, sales_price, sales_description, can_sell, can_purchase, is_pos_available, weight, company_id)
  values (v_batch, 'goods', true, (select id from catalog.category where name in ('Office Supplies','Products') order by (name = 'Office Supplies') desc, id limit 1), v_unit, v_batch_price,
          demo.fl(p_blueprint, 'batch.description', 'Everything a new colleague needs on day one, packed by our team.'), true, false, true, case when v_own then null else 2.4 end, v_cid) returning id into v_box;
  insert into catalog.product (name, kind, is_stocked, category_id, unit_id, sales_price, can_sell, can_purchase, weight, company_id)
  values (demo.fl(p_blueprint, 'made.component', 'Booth frame & door kit'), 'goods', true, v_cat, v_unit, 0, false, true, case when v_own then null else 38 end, v_cid) returning id into v_frame;
  update catalog.variant set sku = case when v_own then 'MFG-KIT' else 'MFG-KIT-DESK' end, cost = 0 where product_id = v_kit returning id into v_kit_v;
  update catalog.variant set sku = case when v_own then 'MFG-MADE' else 'MFG-BOOTH-1P' end, cost = case when v_own then round(v_price * 0.54) else 1900 end, barcode = demo.ean13(id) where product_id = v_booth returning id into v_booth_v;
  update catalog.variant set sku = case when v_own then 'MFG-BATCH' else 'MFG-BOX-WLC' end, cost = case when v_own then round(v_batch_price * 0.48, 2) else 120 end, barcode = demo.ean13(id) where product_id = v_box returning id into v_box_v;
  update catalog.variant set sku = 'CMP-FRAME-KIT', cost = case when v_own then round(v_price * 0.14) else 480 end, barcode = demo.ean13(id) where product_id = v_frame returning id into v_frame_v;
  if v_sup is not null then
    insert into catalog.supplier_price (party_id, product_id, price, currency_id, min_qty, lead_days, sequence, supplier_sku) values (v_sup, v_frame, case when v_own then round(v_price * 0.14) else 480 end, (select id from core.currency where code = 'EUR'), 0, 21, 1, 'FRM-KIT-01');
  end if;
  m := inventory.adjust(v_frame_v, w.stock_location_id, 14, null, 'Opening inventory'); perform demo.dated('inventory.movement', m, (current_date - 366)::date);

  -- work centres and bills of materials
  insert into mfg.work_center (company_id, name, code, capacity, efficiency_percent, cost_per_hour, setup_minutes, cleanup_minutes, oee_target) values (p_company, demo.fl(p_blueprint, 'lines.0.stations.0.name', 'Assembly line'), demo.fl(p_blueprint, 'lines.0.stations.0.code', 'ASM'), 2, 95, 60, 15, 10, 85) returning id into wc_asm;
  insert into mfg.work_center (company_id, name, code, capacity, cost_per_hour, setup_minutes, cleanup_minutes) values (p_company, demo.fl(p_blueprint, 'lines.0.stations.2.name', 'Packing station'), demo.fl(p_blueprint, 'lines.0.stations.2.code', 'PCK'), 1, 35, 5, 5) returning id into wc_pack;
  insert into mfg.bom (company_id, product_id, code, type, quantity, unit_id) values (p_company, v_kit, case when v_own then 'BOM-KIT' else 'BOM-KIT-DESK' end, 'kit', 1, v_unit) returning id into b_kit;
  insert into mfg.bom_line (bom_id, variant_id, quantity, unit_id, sequence) values (b_kit, c_desk, 1, v_unit, 10), (b_kit, c_chair, 1, v_unit, 20), (b_kit, c_arm, 1, v_unit, 30);
  insert into mfg.bom (company_id, product_id, code, type, quantity, unit_id, consumption, lead_days) values (p_company, v_booth, case when v_own then 'BOM-MADE' else 'BOM-BOOTH' end, 'manufacture', 1, v_unit, 'warning', 5) returning id into b_booth;
  insert into mfg.bom_operation (bom_id, name, work_center_id, sequence, duration_minutes, instructions) values (b_booth, demo.fl(p_blueprint, 'made.steps.0', 'Frame assembly'), wc_asm, 10, 90, case when v_own then null else 'Bolt the frame kit, fit the door and the ventilation unit.' end) returning id into op1;
  insert into mfg.bom_operation (bom_id, name, work_center_id, sequence, duration_minutes, instructions) values (b_booth, demo.fl(p_blueprint, 'made.steps.1', 'Panel mounting'), wc_asm, 20, 60, case when v_own then null else 'Mount six felt panels, cable the worktop.' end) returning id into op2;
  insert into mfg.bom_operation (bom_id, name, work_center_id, sequence, duration_minutes, instructions) values (b_booth, demo.fl(p_blueprint, 'made.steps.2', 'Quality check'), wc_asm, 30, 20, case when v_own then null else 'Door seal, light, ventilation, acoustic test.' end) returning id into op3;
  insert into mfg.bom_line (bom_id, variant_id, quantity, unit_id, sequence, operation_id) values (b_booth, v_frame_v, 1, v_unit, 10, op1), (b_booth, c_panel, 6, v_unit, 20, op2), (b_booth, c_dock, 1, v_unit, 30, op2);
  insert into mfg.bom (company_id, product_id, code, type, quantity, unit_id, consumption) values (p_company, v_box, case when v_own then 'BOM-BATCH' else 'BOM-BOX-10' end, 'manufacture', 10, v_unit, 'strict') returning id into b_box;
  insert into mfg.bom_operation (bom_id, name, work_center_id, sequence, duration_minutes) values (b_box, demo.fl(p_blueprint, 'batch.step', 'Packing'), wc_pack, 10, 40) returning id into op4;
  insert into mfg.bom_line (bom_id, variant_id, quantity, unit_id, sequence, operation_id) values (b_box, c_note, 10, v_unit, 10, op4), (b_box, c_pen, 10, v_unit, 20, op4), (b_box, c_org, 10, v_unit, 30, op4), (b_box, c_head, 10, v_unit, 40, op4);
  insert into mfg.bom_byproduct (bom_id, variant_id, quantity, unit_id, cost_share_percent) select b_booth, va.id, 1, v_unit, 2 from catalog.variant va where va.id = c_org and c_org <> c_dock limit 1;

  -- production orders: done (with work orders started and finished), partially done with a backorder, in progress, confirmed, draft, cancelled
  for mo in select * from unnest(array[1, 2, 3, 4, 5, 6, 7]) loop
    insert into mfg.production_order (company_id, variant_id, quantity, bom_id, warehouse_id, planned_start, deadline_at, owner_id, origin, priority, note)
    values (p_company, case when mo in (1, 3, 5, 7) then v_booth_v else v_box_v end, case mo when 1 then 2 when 2 then 25 when 3 then 1 when 4 then 30 when 5 then 3 when 6 then 20 else 1 end,
            case when mo in (1, 3, 5, 7) then b_booth else b_box end, w.id,
            (current_date - (array[200, 150, 90, 10, -7, -20, 120])[mo])::timestamptz + interval '8 hours', (current_date - (array[195, 145, 85, 5, -12, -25, 115])[mo])::timestamptz,
            v_will, case mo when 1 then 'Showroom order' when 3 then 'Customer order' when 5 then case when v_own then 'Customer order (3 units)' else 'Customer order (3 booths)' end else null end, case when mo = 5 then 1 else 0 end,
            case mo when 7 then 'Cancelled: customer changed the colour, re-planned as a new order.' when 2 then case when v_own then 'First batch; 5 postponed for missing ' || (select p.name from catalog.variant va join catalog.product p on p.id = va.product_id where va.id = c_head) || '.'
                                     else 'First batch of welcome boxes; 5 postponed for missing headsets.' end end)
    returning id into m;
    perform demo.dated('mfg.production_order', m, (current_date - (array[200, 150, 90, 10, -7, -20, 120])[mo])::date);
    v_mos := v_mos + 1;
    continue when mo = 6;                      -- stays draft
    perform mfg.production_confirm(m);
    if mo = 7 then perform mfg.production_cancel(m); continue; end if;
    continue when mo = 5;                      -- confirmed, components reserved, planned next week
    if mo = 4 then                             -- in progress: the first operation has started
      for wo in select id from mfg.work_order where production_id = m order by sequence limit 1 loop perform mfg.work_order_start(wo.id); end loop;
      insert into mfg.time_log (work_center_id, user_id, started_at, ended_at, loss_type, reason) values (wc_pack, v_will, now() - interval '3 hours', now() - interval '2 hours 20 minutes', 'availability', case when v_own then 'Waiting for ' || (select p.name from catalog.variant va join catalog.product p on p.id = va.product_id where va.id = c_head) || ' from receiving' else 'Waiting for headsets from receiving' end);
      continue;
    end if;
    for wo in select id from mfg.work_order where production_id = m order by sequence loop
      perform mfg.work_order_start(wo.id); perform mfg.work_order_stop(wo.id, true);
    end loop;
    if mo = 2 then
      v_back := mfg.production_done(m, 20, 'BOX-' || to_char(current_date - 150, 'YYMM') || '-A');   -- 20 of 25: the rest becomes a backorder
      perform demo.dated('mfg.production_order', v_back, (current_date - 148)::date);
      v_mos := v_mos + 1;
    else
      perform mfg.production_done(m, null, 'PB-' || to_char(current_date - (array[200, 150, 90])[mo], 'YYMM') || '-' || lpad(mo::text, 3, '0'));
    end if;
    v_mo_names := array_append(v_mo_names, (select name from mfg.production_order where id = m));
  end loop;
  -- one booth was dismantled for the showroom move
  v_ub := mfg.unbuild(v_booth_v, 1, w.stock_location_id, b_booth);
  perform demo.dated('mfg.production_order', v_ub, (current_date - 60)::date);

  -- repairs: a customer's chair under warranty (done), one waiting for parts
  insert into mfg.repair_order (company_id, party_id, variant_id, quantity, location_id, under_warranty, owner_id, scheduled_at, note)
  values (p_company, v_cust, c_chair, 1, w.stock_location_id, true, v_will, (current_date - 45)::timestamptz + interval '9 hours', case when v_own then 'Returned under warranty; the faulty part replaced.' else 'Gas lift lost pressure; replaced under warranty.' end) returning id into rep;
  insert into inventory.movement (company_id, variant_id, unit_id, demand_qty, source_location_id, dest_location_id, repair_order_id, repair_part_action, origin)
  values (p_company, c_arm, v_unit, 1, w.stock_location_id, inventory.virtual_location('production', p_company), rep, 'add', 'Repair part');
  perform mfg.repair_set_state(rep, 'confirmed'); perform mfg.repair_set_state(rep, 'under_repair'); perform mfg.repair_set_state(rep, 'done');
  perform demo.dated('mfg.repair_order', rep, (current_date - 45)::date);
  insert into mfg.repair_order (company_id, party_id, variant_id, quantity, location_id, under_warranty, owner_id, scheduled_at, note)
  select p_company, c.party_id, c_desk, 1, w.stock_location_id, false, v_will, (current_date + 4)::timestamptz + interval '9 hours', case when v_own then 'Customer reports a fault; quote sent for the repair.' else 'Desk motor noisy; quote sent for the controller.' end
    from demo.customers(p_company) c order by idx desc limit 1 returning id into rep;
  perform mfg.repair_set_state(rep, 'confirmed');
  perform demo.dated('mfg.repair_order', rep, (current_date - 3)::date);

  -- equipment and maintenance
  st_new := demo.stage('mfg.maintenance_request', 'New request', 1); st_prog := demo.stage('mfg.maintenance_request', 'In progress', 2);
  st_done := demo.stage('mfg.maintenance_request', 'Repaired', 3, false, true, true); st_scrap := demo.stage('mfg.maintenance_request', 'Scrap', 4, false, true, true);
  insert into mfg.equipment (company_id, name, category, serial_no, model, work_center_id, owner_id, technician_id, team, vendor_id, location, cost, effective_on, warranty_until, expected_mtbf_days)
  values (p_company, 'Forklift Linde E16', 'Warehouse', 'LND-E16-' || (4000 + p_company), 'E16', null, v_will, v_will, 'Warehouse', v_sup, 'Warehouse – dock', 24900, current_date - 900, current_date - 170, 180) returning id into eq;
  insert into mfg.maintenance_request (company_id, name, equipment_id, kind, stage_id, priority, owner_id, requested_by, team, scheduled_at, duration_hours, description)
  values (p_company, 'Hydraulic leak on the mast', eq, 'corrective', st_prog, 2, v_will, v_will, 'Warehouse', (current_date - 2)::timestamptz + interval '14 hours', 3, 'Oil under the mast after the morning shift; forklift taken out of service.');
  insert into mfg.maintenance_request (company_id, name, equipment_id, kind, stage_id, priority, owner_id, requested_by, team, scheduled_at, duration_hours, closed_at, description)
  values (p_company, 'Annual inspection', eq, 'preventive', st_done, 1, v_will, v_admin, 'Warehouse', (current_date - 120)::timestamptz + interval '9 hours', 2, (current_date - 120)::timestamptz + interval '11 hours', 'Statutory inspection passed.');
  insert into mfg.equipment (company_id, name, category, serial_no, model, work_center_id, owner_id, technician_id, team, location, cost, effective_on, expected_mtbf_days)
  values (p_company, v_machine, 'Workshop', 'PS-' || (7100 + p_company), case when v_own then null else 'Altendorf F45' end, wc_asm, v_will, v_will, 'Workshop', 'Workshop', 18500, current_date - 600, 365) returning id into eq;
  eq_saw := eq;
  insert into mfg.maintenance_request (company_id, name, equipment_id, work_center_id, kind, stage_id, priority, owner_id, requested_by, team, scheduled_at, duration_hours, rrule, description)
  values (p_company, case when v_own then 'Quarterly service and calibration' else 'Quarterly blade change and calibration' end, eq, wc_asm, 'preventive', st_new, 1, v_will, v_will, 'Workshop', (current_date + 12)::timestamptz + interval '8 hours', 2, 'FREQ=MONTHLY;INTERVAL=3', 'Recurring preventive maintenance.');
  insert into mfg.equipment (company_id, name, category, serial_no, model, owner_id, technician_id, team, location, cost, effective_on)
  values (p_company, v_printer, case when v_own then 'Workshop' else 'IT' end, 'ZBR-' || (300 + p_company), case when v_own then null else 'Zebra ZT411' end, v_will, v_will, 'Warehouse', 'Warehouse – dock', 1290, current_date - 400) returning id into eq;
  eq_lbl := eq;
  insert into mfg.maintenance_request (company_id, name, equipment_id, kind, stage_id, priority, owner_id, requested_by, team, description)
  values (p_company, case when v_own then 'Intermittent fault, to inspect' else 'Labels smudged, print head to clean' end, eq, 'corrective', st_new, 0, v_will, v_will, 'Warehouse',
          case when v_own then 'Stops now and then during the shift.' else 'Every third label is unreadable.' end);
  insert into mfg.equipment (company_id, name, category, serial_no, model, owner_id, technician_id, team, location, cost, effective_on, warranty_until, scrapped_on, active)
  values (p_company, case when v_own then v_machine || ' (old)' else 'Espresso machine – showroom (old)' end, case when v_own then 'Workshop' else 'Showroom' end, 'ESP-' || (20 + p_company),
          case when v_own then null else 'Jura X8' end, v_admin, v_will, case when v_own then 'Workshop' else 'Facilities' end, case when v_own then 'Workshop' else 'Showroom' end,
          2400, current_date - 1500, current_date - 770, current_date - 30, false) returning id into eq;
  insert into mfg.maintenance_request (company_id, name, equipment_id, kind, stage_id, priority, owner_id, requested_by, team, closed_at, description)
  values (p_company, case when v_own then 'Worn out – beyond economic repair' else 'Boiler failure – beyond economic repair' end, eq, 'corrective', st_scrap, 1, v_admin, v_admin,
          case when v_own then 'Workshop' else 'Facilities' end, (current_date - 30)::timestamptz + interval '16 hours',
          case when v_own then 'Replaced by the new ' || lower(v_machine) || '.' else 'Replaced by the Espresso Machine Pro from stock.' end);
  -- the plant floor: one plant in Brussels time with a line the two stations sit on, two shifts, the reasons a station stops
  insert into mfg.plant (company_id, name, code, warehouse_id, timezone, address) values (p_company, demo.fl(p_blueprint, 'plant.name', 'Antwerp plant'), demo.fl(p_blueprint, 'plant.code', 'ANT'), w.id, v_tz,
          demo.fl(p_blueprint, 'plant.city', 'Noorderlaan 140, 2030 Antwerpen')) returning id into v_plant;
  insert into mfg.production_line (company_id, plant_id, name, code, sequence) values (p_company, v_plant, demo.fl(p_blueprint, 'lines.0.name', 'Booth line'), 'L1', 10) returning id into v_line;
  update mfg.work_center set line_id = v_line, sequence = 10 where id = wc_asm;
  update mfg.work_center set line_id = v_line, sequence = 20 where id = wc_pack;
  update mfg.equipment set work_center_id = wc_pack where id = eq_lbl;
  -- the rest of the floor: upholstery between assembly and packing, a panel line feeding it, and a repair bench off any line
  insert into mfg.work_center (company_id, name, code, capacity, cost_per_hour, line_id, sequence, oee_target) values (p_company, demo.fl(p_blueprint, 'lines.0.stations.1.name', 'Upholstery'), demo.fl(p_blueprint, 'lines.0.stations.1.code', 'UPH'), 1, 45, v_line, 15, 80) returning id into wc_uph;
  insert into mfg.production_line (company_id, plant_id, name, code, sequence) values (p_company, v_plant, demo.fl(p_blueprint, 'lines.1.name', 'Panel line'), 'L2', 20) returning id into v_line2;
  insert into mfg.work_center (company_id, name, code, capacity, cost_per_hour, line_id, sequence, oee_target) values (p_company, demo.fl(p_blueprint, 'lines.1.stations.0.name', 'CNC router'), demo.fl(p_blueprint, 'lines.1.stations.0.code', 'CNC'), 1, 80, v_line2, 10, 85) returning id into wc_cnc;
  insert into mfg.work_center (company_id, name, code, capacity, cost_per_hour, line_id, sequence, oee_target) values (p_company, demo.fl(p_blueprint, 'lines.1.stations.1.name', 'Edge bander'), demo.fl(p_blueprint, 'lines.1.stations.1.code', 'EDG'), 1, 50, v_line2, 20, 85) returning id into wc_edg;
  insert into mfg.work_center (company_id, name, code, capacity, cost_per_hour, plant_id) values (p_company, demo.fl(p_blueprint, 'workshop.name', 'Repair bench'), demo.fl(p_blueprint, 'workshop.code', 'RPR'), 1, 40, v_plant) returning id into wc_rpr;
  insert into mfg.shift (company_id, plant_id, name, code, start_time, end_time) values (p_company, v_plant, 'Morning', 'M', '06:00', '14:00') returning id into sh_m;
  insert into mfg.shift (company_id, plant_id, name, code, start_time, end_time) values (p_company, v_plant, 'Afternoon', 'A', '14:00', '22:00') returning id into sh_a;
  insert into mfg.downtime_reason (company_id, code, name, category, planned) values
    (p_company, 'BRK', 'Breakdown', 'breakdown', false), (p_company, 'CHG', 'Changeover', 'changeover', false), (p_company, 'MAT', 'Waiting for material', 'material', false),
    (p_company, 'NOP', 'No operator', 'no_operator', false), (p_company, 'PM', 'Planned maintenance', 'planned', true), (p_company, 'OTH', 'Other', 'other', false);
  -- the wait for headsets at packing, now with its reason and shift; a changeover yesterday; a saw breakdown last week that took two hours
  update mfg.time_log t set reason_id = (select id from mfg.downtime_reason where company_id = p_company and code = 'MAT'), shift_id = mfg.shift_at(t.started_at, v_plant, p_company)
   where t.work_center_id = wc_pack and t.loss_type = 'availability';
  insert into mfg.time_log (work_center_id, user_id, started_at, ended_at, loss_type, reason, reason_id, shift_id)
  values (wc_asm, v_will, (current_date - 1)::timestamptz + interval '13 hours 35 minutes', (current_date - 1)::timestamptz + interval '14 hours', 'availability', case when v_own then 'Changeover to ' || v_batch else 'Booth to box change' end,
          (select id from mfg.downtime_reason where company_id = p_company and code = 'CHG'), sh_m);
  insert into mfg.time_log (work_center_id, user_id, started_at, ended_at, loss_type, reason, reason_id, equipment_id, shift_id)
  values (wc_asm, v_will, (current_date - 6)::timestamptz + interval '9 hours 10 minutes', (current_date - 6)::timestamptz + interval '11 hours 15 minutes', 'availability', case when v_own then 'Fault on the ' || lower(v_machine) else 'Blade guard sensor fault' end,
          (select id from mfg.downtime_reason where company_id = p_company and code = 'BRK'), eq_saw, sh_m);
  insert into mfg.time_log (work_center_id, user_id, started_at, ended_at, loss_type, reason, reason_id, shift_id)
  values (wc_asm, v_will, (current_date - 13)::timestamptz + interval '6 hours', (current_date - 13)::timestamptz + interval '8 hours', 'planned', case when v_own then 'Quarterly service' else 'Quarterly blade change' end,
          (select id from mfg.downtime_reason where company_id = p_company and code = 'PM'), sh_m);
  v_dt := 4;
  -- the finished operations ran on the day their order was planned, in the morning shift, a little slower than standard
  update mfg.time_log t set started_at = s.day + interval '8 hours', ended_at = s.day + interval '8 hours' + make_interval(mins => round(s.expected_minutes * 1.1)::int),
                            shift_id = sh_m
    from (select x.id as work_order_id, x.expected_minutes, coalesce(p.planned_start, p.created_at)::date::timestamptz as day
            from mfg.work_order x join mfg.production_order p on p.id = x.production_id where p.company_id = p_company and x.state = 'done') s
   where t.work_order_id = s.work_order_id;
  update mfg.work_order x set started_at = t.started_at, finished_at = t.ended_at, actual_minutes = round(extract(epoch from t.ended_at - t.started_at) / 60.0, 2)
    from mfg.time_log t where t.work_order_id = x.id and x.state = 'done';
  -- today: the assembly line started the next booth's frame an hour ago; packing ran until the headsets ran out
  for wo2 in select x.id from mfg.work_order x join mfg.production_order p on p.id = x.production_id
             where p.company_id = p_company and x.work_center_id = wc_asm and x.state in ('pending', 'ready') and p.state = 'confirmed' order by p.id, x.sequence limit 1 loop
    perform mfg.work_order_start(wo2.id);
    update mfg.time_log set started_at = now() - interval '55 minutes', user_id = v_will, shift_id = mfg.shift_at(now(), v_plant, p_company) where work_order_id = wo2.id and ended_at is null;
    update mfg.work_order set started_at = now() - interval '55 minutes' where id = wo2.id;
    perform mfg.work_order_output(wo2.id, 1, 0, null, case when v_own then 'First unit of the order' else 'First frame of the order' end);
    update mfg.output_log set at = now() - interval '20 minutes', shift_id = mfg.shift_at(now(), v_plant, p_company) where work_order_id = wo2.id;
  end loop;
  insert into mfg.time_log (work_center_id, user_id, started_at, ended_at, loss_type, shift_id)
  values (wc_pack, v_will, now() - interval '5 hours', now() - interval '3 hours', 'productive', sh_m);
  -- the assembly line ran before yesterday's changeover and before last week's breakdown
  insert into mfg.time_log (work_center_id, user_id, started_at, ended_at, loss_type, shift_id) values
    (wc_asm, v_will, (current_date - 1)::timestamptz + interval '8 hours', (current_date - 1)::timestamptz + interval '13 hours 30 minutes', 'productive', sh_m),
    (wc_asm, v_will, (current_date - 6)::timestamptz + interval '6 hours 30 minutes', (current_date - 6)::timestamptz + interval '9 hours 5 minutes', 'productive', sh_m),
    (wc_asm, v_will, (current_date - 6)::timestamptz + interval '11 hours 20 minutes', (current_date - 6)::timestamptz + interval '14 hours', 'productive', sh_m);
  -- what the finished operations made: their quantity, with a little scrap at assembly
  select id into v_scrap from core.lookup where scope = 'inventory.scrap_reason' order by id limit 1;
  for wo2 in select x.id, x.work_center_id, x.finished_at, p.quantity, x.sequence from mfg.work_order x join mfg.production_order p on p.id = x.production_id
             where p.company_id = p_company and x.state = 'done' loop
    insert into mfg.output_log (work_order_id, work_center_id, user_id, shift_id, at, good_qty, scrap_qty, scrap_reason_id, note)
    values (wo2.id, wo2.work_center_id, v_will, mfg.shift_at(coalesce(wo2.finished_at, now()), v_plant, p_company), coalesce(wo2.finished_at, now()),
            wo2.quantity, case when wo2.work_center_id = wc_asm and wo2.sequence = 10 then 1 else 0 end, case when wo2.work_center_id = wc_asm and wo2.sequence = 10 then v_scrap end,
            case when wo2.work_center_id = wc_asm and wo2.sequence = 10 then case when v_own then 'One ' || lower(demo.fl(p_blueprint, 'made.component', 'part')) || ' damaged in transport' else 'One frame kit bent in transport' end end);
    update mfg.work_order set produced_qty = wo2.quantity, scrap_qty = case when wo2.work_center_id = wc_asm and wo2.sequence = 10 then 1 else 0 end where id = wo2.id;
    v_out := v_out + 1;
  end loop;
  -- the rest of the floor today: upholstery ran, then stopped for its scheduled service; the router ran, then began a
  -- changeover to oak panels; the edge bander ran and now waits; the repair bench has nothing on it
  insert into mfg.time_log (work_center_id, user_id, started_at, ended_at, loss_type, shift_id) values
    (wc_uph, v_will, now() - interval '3 hours', now() - interval '25 minutes', 'productive', sh_m),
    (wc_cnc, v_will, now() - interval '4 hours', now() - interval '1 hour 10 minutes', 'productive', sh_m),
    (wc_cnc, v_will, now() - interval '1 hour 10 minutes', now() - interval '50 minutes', 'availability', sh_m),
    (wc_cnc, v_will, now() - interval '50 minutes', now() - interval '12 minutes', 'productive', sh_m),
    (wc_edg, v_will, now() - interval '3 hours 30 minutes', now() - interval '40 minutes', 'productive', sh_m);
  update mfg.time_log set reason_id = (select id from mfg.downtime_reason where company_id = p_company and code = 'MAT'), reason = demo.fl(p_blueprint, 'stops.material', 'Waiting for MDF sheets')
   where work_center_id = wc_cnc and loss_type = 'availability' and ended_at is not null and started_at > now() - interval '2 hours';
  perform mfg.downtime_start(wc_uph, 'PM', demo.fl(p_blueprint, 'stops.planned', 'Sewing machine service, as scheduled'));
  update mfg.time_log set started_at = now() - interval '25 minutes', user_id = v_will where work_center_id = wc_uph and ended_at is null;
  perform mfg.downtime_start(wc_cnc, 'CHG', demo.fl(p_blueprint, 'stops.changeover', 'Switching to 18 mm oak panels'));
  update mfg.time_log set started_at = now() - interval '12 minutes', user_id = v_will where work_center_id = wc_cnc and ended_at is null;
  v_dt := v_dt + 3;
  -- and right now: the label printer at packing has failed (the breakdown-response workflow picks this up when seeded)
  perform mfg.downtime_start(wc_pack, 'BRK', demo.fl(p_blueprint, 'stops.breakdown', 'Label printer jams every second label'), eq_lbl);
  update mfg.time_log set started_at = now() - interval '35 minutes', user_id = v_will where work_center_id = wc_pack and ended_at is null and loss_type = 'availability';
  v_dt := v_dt + 1;

  return jsonb_build_object('products', 4, 'boms', 3, 'work_centers', 6, 'plants', 1, 'lines', 2, 'shifts', 2, 'downtime_logs', v_dt, 'output_logs', v_out, 'production_orders', v_mos, 'done', (select count(*) from mfg.production_order where company_id = p_company and state = 'done' and kind = 'manufacture'),
                            'work_orders', (select count(*) from mfg.work_order w2 join mfg.production_order p on p.id = w2.production_id where p.company_id = p_company), 'unbuilds', 1, 'repairs', 2,
                            'equipment', 4, 'maintenance_requests', 5);
end $$;
comment on function demo.seed_mfg(bigint, jsonb) is 'Demo module: BoMs (kit and manufactured), work centres, production orders through completion with a backorder, an unbuild, repairs, equipment and maintenance.';

create or replace function demo.seed_pos(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  w inventory.warehouse := demo.warehouse(p_company); pm_cash bigint; pm_card bigint; pm_acct bigint; cfg bigint; ses bigint; o bigint; i int; k int; v_n int := demo.n(p_blueprint, 'pos_tickets', 20);
  items bigint[]; cat_cof bigint; cat_sup bigint; v_lines jsonb; v_total numeric; v_cash boolean; v_party bigint; v_day date; v_cashj accounting.journal; v_tickets int := 0; v_refund bigint; v_invoiced int := 0;
  contacts bigint[]; v_team bigint; v_entry bigint; v_rec int := 0; v_cashier bigint := coalesce(demo.user_by_role(p_company, 'pos_user'), demo.admin(p_company)); r record;
begin
  if w.id is null then return jsonb_build_object('tickets', 0); end if;
  perform demo.as_user(v_cashier);   -- sessions and tickets belong to the cashier who opened them
  select j.* into v_cashj from accounting.journal j where j.id = demo.journal(p_company, 'CSH');
  insert into pos.payment_method (company_id, name, kind, journal_id, sequence) values (p_company, 'Cash', 'cash', v_cashj.id, 10) returning id into pm_cash;
  insert into pos.payment_method (company_id, name, kind, journal_id, terminal, sequence) values (p_company, 'Card terminal', 'bank', demo.journal(p_company, 'BNK'), 'adyen', 20) returning id into pm_card;
  insert into pos.payment_method (company_id, name, kind, sequence) values (p_company, 'Customer account', 'pay_later', 30) returning id into pm_acct;
  if jsonb_typeof(p_blueprint #> '{story,pos,categories}') = 'array' then
    -- the business's own screen categories, each with the products it files there: the till sells those and nothing else,
    -- one product per name (a product made in the workshop may share its name with the catalogue's)
    update catalog.product set is_pos_available = false where id in (select id from demo.products(p_company));
    for r in select x ->> 'name' as name, x -> 'products' as products, ord from jsonb_array_elements(p_blueprint #> '{story,pos,categories}') with ordinality x(x, ord) loop
      insert into pos.category (name, sequence, color) values (r.name, r.ord * 10, (r.ord * 3 % 10)::smallint) returning id into cat_cof;
      update catalog.product p set is_pos_available = true, pos_category_ids = array[cat_cof]
       where p.id in (select min(id) from demo.products(p_company) group by name) and p.name in (select jsonb_array_elements_text(r.products));
    end loop;
  elsif p_blueprint ? 'products' then
    -- a business of its own without a story: its goods, under a name that fits any trade
    insert into pos.category (name, sequence, color) values ('Products', 10, 2) returning id into cat_cof;
    update catalog.product p set is_pos_available = true, pos_category_ids = array[cat_cof]
     where p.id in (select id from demo.products(p_company)) and p.can_sell and p.kind = 'goods';
  else
    insert into pos.category (name, sequence, color) values ('Coffee & tea', 10, 2) returning id into cat_cof;
    insert into pos.category (name, sequence, color) values ('Office supplies', 20, 5) returning id into cat_sup;
    update catalog.product p set is_pos_available = true, pos_category_ids = array[case when c.name = 'Coffee & Pantry' then cat_cof else cat_sup end]
      from catalog.category c where c.id = p.category_id and p.id in (select id from demo.products(p_company)) and (p.is_pos_available or c.name in ('Coffee & Pantry','Office Supplies')) and p.kind = 'goods';
  end if;
  select array_agg(va.id order by va.id) into items from demo.products(p_company) p join catalog.variant va on va.product_id = p.id and va.active where p.is_pos_available and p.sales_price < 800;
  if items is null then select array_agg(va.id order by p.sales_price) into items from demo.products(p_company) p join catalog.variant va on va.product_id = p.id and va.active where p.kind = 'goods' limit 8; end if;
  if items is null then return jsonb_build_object('tickets', 0); end if;   -- a services business has nothing to sell over the counter
  update catalog.product set is_pos_available = true where id in (select product_id from catalog.variant where id = any(items));
  select id into v_team from crm.team where company_id = p_company order by sequence limit 1;
  insert into pos.register (company_id, name, warehouse_id, sale_journal_id, payment_method_ids, team_id, receipt_header, receipt_footer, settings)
  values (p_company, demo.st(p_blueprint, 'pos.register', case when p_blueprint ? 'products' then 'Shop counter' else 'Showroom shop' end), w.id, demo.journal(p_company, 'INV'), array[pm_cash, pm_card, pm_acct], v_team,
          (select name from core.company where id = p_company) || ' – ' || demo.st(p_blueprint, 'pos.receipt', case when p_blueprint ? 'products' then 'shop' else 'showroom' end),
          demo.st(p_blueprint, 'pos.footer', 'Thank you for your visit. Returns within 14 days with this receipt.'),
          '{"tips": false, "cash_rounding": 0.05, "bills": [5, 10, 20, 50, 100], "print_receipt": true}') returning id into cfg;
  select coalesce(array_agg(demo.contact_of(party_id)), '{}') into contacts from demo.customers(p_company) where cc = demo.company_cc(p_company);

  -- a session nine days ago, closed and posted
  v_day := current_date - 9;
  ses := pos.session_open(cfg, 150, demo.st(p_blueprint, 'pos.float_note', 'Float counted by the showroom host.'));
  perform demo.dated('pos.session', ses, v_day);
  for i in 1 .. v_n loop
    v_lines := '[]';
    for k in 1 .. demo.rint(1, 3) loop
      v_lines := v_lines || jsonb_build_object('variant_id', items[1 + (i * 3 + k * 5) % cardinality(items)], 'quantity', demo.rint(1, 4), 'discount', case when i % 7 = 0 then 10 else 0 end);
    end loop;
    v_party := case when i % 3 = 0 and cardinality(contacts) > 0 then contacts[1 + i % cardinality(contacts)] end;
    v_cash := i % 2 = 0;
    insert into pos.sale (session_id, party_id, service, source, ordered_at, note)
    values (ses, v_party, 'counter', case when i % 9 = 0 then 'kiosk' else 'pos' end, v_day::timestamp + make_interval(hours => 9 + (i * 23) % 9, mins => (i * 17) % 60), case when i = 4 then demo.st(p_blueprint, 'pos.ticket_note', 'Gift wrapping') end) returning id into o;
    insert into pos.sale_line (sale_id, variant_id, quantity, discount) select o, (l ->> 'variant_id')::bigint, (l ->> 'quantity')::numeric, (l ->> 'discount')::numeric from jsonb_array_elements(v_lines) l;
    if i = 6 and v_party is not null then update pos.sale set to_invoice = true where id = o; v_invoiced := v_invoiced + 1; end if;
    select gross_total into v_total from pos.sale where id = o;
    perform pos.sale_pay(o, case when v_cash then jsonb_build_array(jsonb_build_object('payment_method_id', pm_cash, 'amount', ceil(v_total / 5) * 5))   -- paid with notes, change returned
                                 else jsonb_build_array(jsonb_build_object('payment_method_id', pm_card, 'amount', v_total, 'transaction_ref', 'ADY-' || lpad((100000 + i * 731)::text, 6, '0'))) end);
    v_tickets := v_tickets + 1;
    if i = 3 then v_refund := o; end if;
  end loop;
  -- a customer came back with a faulty item: refunded in cash
  o := pos.sale_refund(v_refund, jsonb_build_object((select min(id) from pos.sale_line where sale_id = v_refund)::text, 1));
  select gross_total into v_total from pos.sale where id = o;
  perform pos.sale_pay(o, jsonb_build_array(jsonb_build_object('payment_method_id', pm_cash, 'amount', v_total)));
  update pos.sale set ordered_at = v_day::timestamp + interval '17 hours 10 minutes' where id = o;
  v_tickets := v_tickets + 1;
  -- close: the drawer is 2.50 over when the journal knows where to book the difference
  select cash_opening + coalesce((select sum(p.amount) from pos.payment p join pos.sale x on x.id = p.sale_id where x.session_id = ses and p.payment_method_id = pm_cash), 0) into v_total from pos.session where id = ses;
  v_entry := pos.session_close(ses, case when v_cashj.profit_account_id is not null then v_total + 2.50 else v_total end, 'Counted twice. Receipt roll replaced.');
  if v_entry is not null then perform demo.dated('accounting.journal_entry', v_entry, (v_day)::date); end if;
  update pos.session set opened_at = v_day + interval '8 hours 45 minutes', closed_at = v_day + interval '18 hours 5 minutes' where id = ses;
  -- today's session, still open (its times are set, so the back-dating leaves them on today)
  ses := pos.session_open(cfg, 150);
  update pos.session set opened_at = now() - interval '2 hours 40 minutes' where id = ses;
  for i in 1 .. least(4, v_n) loop
    insert into pos.sale (session_id, party_id, ordered_at) values (ses, case when i = 2 and cardinality(contacts) > 0 then contacts[1] end, now() - make_interval(mins => (5 - i) * 31)) returning id into o;
    insert into pos.sale_line (sale_id, variant_id, quantity) values (o, items[1 + (i * 7) % cardinality(items)], i), (o, items[1 + (i * 11) % cardinality(items)], 1);
    select gross_total into v_total from pos.sale where id = o;
    if i = 2 then perform pos.sale_pay(o, jsonb_build_array(jsonb_build_object('payment_method_id', pm_acct, 'amount', v_total)));   -- on the customer's account
    elsif i < 4 then perform pos.sale_pay(o, jsonb_build_array(jsonb_build_object('payment_method_id', pm_card, 'amount', v_total, 'transaction_ref', 'ADY-' || lpad((200000 + i)::text, 6, '0'))));
    end if;   -- the fourth ticket is still open at the counter
    v_tickets := v_tickets + 1;
  end loop;
  perform demo.as_user(null);
  return jsonb_build_object('registers', 1, 'sessions', 2, 'tickets', v_tickets, 'refunds', 1, 'invoiced_tickets', v_invoiced, 'payment_methods', 3,
                            'session_entry', (select name from accounting.journal_entry where id = v_entry));
end $$;
comment on function demo.seed_pos(bigint, jsonb) is 'Demo module: payment methods, screen categories, a register, a closed session posted to the books (cash and card tickets, a refund, an invoiced ticket, a cash difference) and today''s open session.';

create or replace function demo.seed_projects(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  u_mgr bigint := demo.sales_manager(p_company); u_admin bigint := demo.admin(p_company); u_will bigint := coalesce(demo.user_by_role(p_company, 'inventory_user'), u_admin);
  reps bigint[] := demo.user_ids_by_role(p_company, 'sales_user'); u_sam bigint; u_sue bigint; u_hana bigint := coalesce(demo.user_by_role(p_company, 'hr_officer'), u_admin);
  pr bigint; t bigint; r record; k int; st record; e bigint; d date; par bigint; v_tasks int := 0; v_ts int := 0; v_n int := demo.n(p_blueprint, 'projects', 3); v_idx int := 0;
  s_backlog bigint := demo.stage('project.task', 'Backlog', 1); s_prog bigint := demo.stage('project.task', 'In Progress', 2); s_rev bigint := demo.stage('project.task', 'Review', 3);
  s_done bigint := demo.stage('project.task', 'Done', 4, false, true, true);
  p_planned bigint := demo.stage('project.project', 'Planned', 1); p_prog bigint := demo.stage('project.project', 'In Progress', 2); p_closed bigint := demo.stage('project.project', 'Closed', 3, false, true, true);
  techs bigint[]; consultant bigint; cust1 text; cust2 text; v_sector text := demo.bp(p_blueprint, 'sector', 'wholesale');
  t1 text[] := demo.stl(p_blueprint, 'projects.0.tasks', array['Site survey and measurements', 'Space plan: floors 3 and 4', 'Client sign-off on layout', 'Order furniture (120 workstations)', 'Install acoustic panels', 'Assemble sit-stand desks floor 3', 'Assemble sit-stand desks floor 4', 'Meeting room AV installation', 'IT desk setup (docking + monitors)', 'Snag list walkthrough with facility manager', 'Handover and training', 'Final invoice and project close']);
  t2 text[] := demo.stl(p_blueprint, 'projects.1.tasks', array['Kick-off workshop with management', 'Occupancy sensor data analysis', 'Employee survey (450 respondents)', 'Desk-sharing ratio recommendation', 'Ergonomic audit – production offices', 'Budget estimate for phase 2', 'Final report and presentation', 'Proposal for furniture roll-out']);
  ms text[] := demo.stl(p_blueprint, 'projects.0.milestones', array['Design approved', 'Fit-out complete', 'Handover']);
  ms2 text[] := demo.stl(p_blueprint, 'projects.1.milestones', array['Research complete', 'Recommendations delivered']);
  ms3 text[] := demo.stl(p_blueprint, 'projects.2.milestones', array['Showroom ready', 'Launch']);
  t3 text[] := demo.stl(p_blueprint, 'projects.2.tasks', array['Choose new flooring supplier', 'Remove old display furniture', 'Paint and lighting works', 'Install lounge and meeting zones', 'Coffee corner with espresso demo', 'Product labels and QR codes', 'Photo shoot for website', 'Opening event invitations', 'Customer opening evening', 'Snag list']);
begin
  u_sam := coalesce(reps[1], u_mgr); u_sue := coalesce(reps[2], reps[1], u_mgr);
  select array_agg(id) into techs from hr.employee where company_id = p_company and active and (job_title ilike '%technician%' or job_title ilike '%specialist%' or job_title ilike '%operator%');
  if techs is null then select array_agg(id) into techs from (select id from hr.employee where company_id = p_company and active order by id desc limit 3) x; end if;
  select id into consultant from hr.employee where company_id = p_company and active order by (job_title ilike '%consultant%') desc, id limit 1;
  select name into cust1 from demo.customers(p_company) order by idx limit 1;
  select name into cust2 from demo.customers(p_company) where name <> cust1 order by (industry = 'manufacturing') desc, idx limit 1;
  if cust1 is null or techs is null then return jsonb_build_object('projects', 0); end if;

  drop table if exists demo_task;
  create temp table demo_task (project int, name text, stage text, owner text, hours numeric, start_offset int, prio int) on commit drop;
  insert into demo_task values
   (1,t1[1],'Done','maria',6,150,1), (1,t1[2],'Done','maria',16,140,2), (1,t1[3],'Done','maria',2,120,1),
   (1,t1[4],'Done','will',4,110,1), (1,t1[5],'Done','will',28,80,0), (1,t1[6],'Done','will',40,60,1),
   (1,t1[7],'Review','will',36,35,1), (1,t1[8],'In Progress','will',18,20,2), (1,t1[9],'In Progress','sam',22,15,1),
   (1,t1[10],'Backlog','maria',0,-10,0), (1,t1[11],'Backlog','maria',0,-20,0), (1,t1[12],'Backlog','maria',0,-30,0),
   (2,t2[1],'Done','sue',8,100,1), (2,t2[2],'Done','sue',20,90,0), (2,t2[3],'Done','sue',12,75,0),
   (2,t2[4],'Review','sue',14,40,2), (2,t2[5],'In Progress','sue',10,25,1), (2,t2[6],'In Progress','maria',4,12,1),
   (2,t2[7],'Backlog','sue',0,-14,1), (2,t2[8],'Backlog','sue',0,-25,0), (3,t3[1],'Done','admin',3,70,0),
   (3,t3[2],'Done','will',12,55,0), (3,t3[3],'Done','admin',6,45,0), (3,t3[4],'In Progress','will',16,20,1),
   (3,t3[5],'In Progress','will',6,10,0), (3,t3[6],'Review','hana',4,8,0), (3,t3[7],'Backlog','sue',0,-7,0),
   (3,t3[8],'Backlog','maria',0,-15,2), (3,t3[9],'Backlog','maria',0,-28,1), (3,t3[10],'Backlog','will',0,-30,0);
  for r in select * from (values
      (1, cust1 || ' – ' || demo.st(p_blueprint, 'projects.0.name', 'HQ office fit-out'),
          demo.st(p_blueprint, 'projects.0.description', 'Fit-out of floors 3 and 4 of the customer''s headquarters: 120 sit-stand workstations, acoustic treatment, 6 meeting rooms with AV.'), cust1, 'maria', 160, -30, 520::numeric, 'at_risk'),
      (2, cust2 || ' – ' || demo.st(p_blueprint, 'projects.1.name', 'Hybrid workplace study'),
          demo.st(p_blueprint, 'projects.1.description', 'Consulting assignment: hybrid-work policy, desk-sharing ratio and ergonomic audit.'), cust2, 'sue', 110, -25, 160, 'on_track'),
      (3, demo.st(p_blueprint, 'projects.2.name', 'Showroom refurbishment'),
          demo.st(p_blueprint, 'projects.2.description', 'Internal project: new showroom layout at the head office, lounge and coffee demo corner.'), null, 'admin', 75, -30, 120, 'on_track')) p(n, name, descr, cust, owner, started, ends, hours, status)
     where p.n <= v_n loop
    insert into project.project (company_id, name, description, party_id, owner_id, stage_id, visibility, allows_timesheets, billing, starts_on, ends_on, allocated_hours, status)
    values (p_company, r.name, r.descr, (select party_id from demo.customers(p_company) where name = r.cust), case r.owner when 'maria' then u_mgr when 'sue' then u_sue else u_admin end,
            p_prog, case when r.n = 1 then 'portal' else 'employees' end, true, 'none', current_date - r.started, current_date - r.ends, r.hours, r.status)
    returning id into pr;
    insert into project.status_update (project_id, name, status, progress_percent, description, owner_id, date)
    values (pr, 'Monthly update', r.status, case when r.status = 'at_risk' then 55 else 60 end,
            case when r.status = 'at_risk' then demo.st(p_blueprint, 'projects.0.update', 'Floor 4 desks delayed by two weeks: supplier backorder on 180 cm desk frames. Handover moved to early next month.')
                 else 'On schedule. Remaining work is mostly finishing and handover.' end,
            case r.owner when 'maria' then u_mgr when 'sue' then u_sue else u_admin end, current_date - 6);
    k := 0;
    for st in select * from demo_task where project = r.n loop
      k := k + 1;
      d := current_date - st.start_offset;
      insert into project.task (project_id, company_id, name, stage_id, state, priority, sequence, owner_id, allocated_hours, deadline_at, planned)
      values (pr, p_company, st.name, case st.stage when 'Done' then s_done when 'Review' then s_rev when 'In Progress' then s_prog else s_backlog end,
              case st.stage when 'Done' then 'done' when 'Review' then 'approved' else 'in_progress' end, st.prio, k * 10,
              case st.owner when 'maria' then u_mgr when 'will' then u_will when 'sam' then u_sam when 'sue' then u_sue when 'hana' then u_hana else u_admin end,
              greatest(st.hours, 4) + 4, (d + 14)::timestamptz, tstzrange(d::timestamptz, (d + 10)::timestamptz))
      returning id into t;
      v_tasks := v_tasks + 1;
      if st.stage = 'Done' then update project.task set closed_at = (d + 9)::timestamptz where id = t; end if;
      if st.owner = 'will' then insert into project.task_assignee values (t, u_will) on conflict do nothing; end if;
      if st.hours > 0 then
        e := case when r.n = 2 then consultant when st.owner = 'will' then demo.pickb(techs)
                  else coalesce((select id from hr.employee where company_id = p_company and user_id = case st.owner when 'maria' then u_mgr when 'sam' then u_sam when 'sue' then u_sue when 'hana' then u_hana else u_admin end limit 1), consultant) end;
        while st.hours > 0 loop
          perform project.log_time(t, least(st.hours, demo.rint(2, 8)), demo.pick(array['On site','Preparation','Client meeting','Assembly','Documentation','Coordination with supplier','Travel and setup']),
                                   least(d + demo.rint(0, 9), current_date), e);
          st.hours := st.hours - 8; v_ts := v_ts + 1;
        end loop;
      end if;
    end loop;
    -- dependencies: the last two tasks wait for the one before
    insert into project.task_dependency
    select x.id, x.prev from (select id, lag(id) over (order by sequence) as prev, row_number() over (order by sequence desc) as rn from project.task where project_id = pr) x where x.rn <= 2 and x.prev is not null;
    update project.task set name = name where project_id = pr and id in (select task_id from project.task_dependency);
    -- work breakdown: an umbrella task over the tasks that are really its parts, milestones per phase
    if r.n = 1 then
      insert into project.task (project_id, company_id, name, stage_id, state, priority, sequence, owner_id, description)
      select pr, p_company, demo.st(p_blueprint, 'projects.0.umbrella', 'Workstation roll-out (floors 3–4)'), stage_id, 'in_progress', 1, 38, owner_id,
             demo.st(p_blueprint, 'projects.0.umbrella_note', 'Umbrella task: ordering and assembling the 120 workstations.') from project.task where project_id = pr and sequence = 60 returning id into par;
      update project.task set parent_id = par where project_id = pr and sequence in (40, 60, 70);
      insert into project.milestone (project_id, name, deadline) values (pr, ms[1], current_date - 45), (pr, ms[2], current_date + 10), (pr, ms[3], current_date + 30);
      update project.task t set milestone_id = m.id from project.milestone m where t.project_id = pr and m.project_id = pr
         and m.name = case when t.sequence <= 30 then ms[1] when t.sequence <= 90 then ms[2] else ms[3] end;
    elsif r.n = 2 then
      insert into project.task (project_id, company_id, name, stage_id, state, priority, sequence, owner_id, description)
      select pr, p_company, demo.st(p_blueprint, 'projects.1.umbrella', 'Field research'), stage_id, 'in_progress', 0, 15, owner_id,
             demo.st(p_blueprint, 'projects.1.umbrella_note', 'Umbrella task: everything measured on site before the recommendation.') from project.task where project_id = pr and sequence = 30 returning id into par;
      update project.task set parent_id = par where project_id = pr and sequence in (20, 30, 50);
      insert into project.milestone (project_id, name, deadline) values (pr, ms2[1], current_date - 20), (pr, ms2[2], current_date + 15);
      update project.task t set milestone_id = m.id from project.milestone m where t.project_id = pr and m.project_id = pr and m.name = case when t.sequence <= 50 then ms2[1] else ms2[2] end;
    else
      insert into project.task (project_id, company_id, name, stage_id, state, priority, sequence, owner_id, description)
      select pr, p_company, demo.st(p_blueprint, 'projects.2.umbrella', 'Opening event'), stage_id, 'in_progress', 1, 75, owner_id,
             demo.st(p_blueprint, 'projects.2.umbrella_note', 'Umbrella task: invitations and the customer opening evening.') from project.task where project_id = pr and sequence = 90 returning id into par;
      update project.task set parent_id = par where project_id = pr and sequence in (80, 90);
      insert into project.milestone (project_id, name, deadline) values (pr, ms3[1], current_date + 5), (pr, ms3[2], current_date + 20);
      update project.task t set milestone_id = m.id from project.milestone m where t.project_id = pr and m.project_id = pr and m.name = case when t.sequence <= 60 then ms3[1] else ms3[2] end;
    end if;
    v_tasks := v_tasks + 1;
  end loop;
  -- a milestone whose every task is done has been reached
  update project.milestone ms set reached_at = x.done_at
    from (select m.id, coalesce(max(t.closed_at), now()) as done_at from project.milestone m join project.project p on p.id = m.project_id join project.task t on t.milestone_id = m.id
           where p.company_id = p_company group by m.id having bool_and(t.state = 'done')) x where x.id = ms.id;
  -- a project template, ready to copy for the next customer project
  insert into project.project (company_id, name, description, owner_id, stage_id, is_template, allows_timesheets, billing)
  values (p_company, demo.st(p_blueprint, 'template.name', 'Template – office fit-out'), demo.st(p_blueprint, 'template.description', 'Standard task list for a fit-out project.'), u_mgr, p_planned, true, true, 'none') returning id into pr;
  insert into project.task (project_id, company_id, name, stage_id, sequence, allocated_hours, is_template)
  select pr, p_company, x.name, s_backlog, x.seq * 10, x.hours, true
    from unnest(demo.stl(p_blueprint, 'template.tasks', array['Site survey', 'Space plan', 'Customer sign-off', 'Order and delivery', 'Installation', 'Handover']), array[8, 16, 2, 4, 40, 4]) with ordinality x(name, hours, seq);
  drop table demo_task;
  return jsonb_build_object('projects', v_n, 'tasks', v_tasks, 'timesheets', v_ts, 'milestones', (select count(*) from project.milestone m join project.project p on p.id = m.project_id where p.company_id = p_company), 'templates', 1);
end $$;
comment on function demo.seed_projects(bigint, jsonb) is 'Demo module: customer and internal projects with tasks, sub-tasks, milestones, dependencies, timesheets, a status update and a template.';

create or replace function demo.seed_sales(p_company bigint, p_blueprint jsonb) returns jsonb language plpgsql as $$
declare
  i int; so bigint; d date; age int; x float; target text; cust record; v_owner bigint; inv bigint; t record; nl int; k int; v_inv_date date; v_pay_date date; amt numeric;
  v_bnk bigint := demo.journal(p_company, 'BNK'); v_lead bigint; v bigint; price numeric; v_cc text := demo.company_cc(p_company);
  v_n int := demo.n(p_blueprint, 'orders', 100); reps bigint[] := demo.user_ids_by_role(p_company, 'sales_user'); mgr bigint := demo.sales_manager(p_company); owners bigint[];
  goods bigint[] := demo.variants(p_company, 'goods'); services bigint[] := demo.variants(p_company, 'service'); key bigint; v_home int;
  ret bigint; sm record; cn bigint; v_date date; so_r record; v_tr bigint; v_states jsonb;
begin
  perform demo.custom_field('sales.sales_order','delivery_instructions','Delivery instructions','text',null,'Shown on the delivery slip.');
  insert into comms.template (code, name, entity, channel, subject, body, recipients)
  select 'sales.quotation', 'Quotation e-mail', 'sales.sales_order', 'email', 'Your quotation {{name}}',
         '<p>Dear customer,</p><p>Please find attached our quotation {{name}} for a total of {{gross_total}}. It is valid until {{valid_until}}.</p><p>Kind regards,</p>', 'party_id'
   where not exists (select 1 from comms.template where code = 'sales.quotation');
  if cardinality(goods) = 0 or not exists (select 1 from demo.customers(p_company)) then return jsonb_build_object('orders', 0); end if;
  insert into sales.quote_template (name, company_id, validity_days, note, lines)
  select demo.st(p_blueprint, 'quote_template.name', 'Workstation starter pack'), p_company, 30, demo.st(p_blueprint, 'quote_template.note', 'Standard offer for a new workstation; installation optional.'),
         (select jsonb_agg(jsonb_build_object('variant_id', va.id, 'quantity', 1, 'name', p.name, 'is_optional', p.kind = 'service')) from (select * from demo.products(p_company) p where p.can_sell order by (p.kind = 'service'), p.sales_price desc limit 4) p join catalog.variant va on va.product_id = p.id and va.active);
  select party_id into key from demo.customers(p_company) order by idx limit 1;
  select count(*) into v_home from demo.customers(p_company) where cc = v_cc;
  owners := case when cardinality(reps) > 0 then reps || reps || reps || array[mgr, mgr, null::bigint] else array[mgr, mgr, null::bigint] end;
  for i in 1..v_n loop
    d := current_date - round(364 * power((v_n - i) / greatest(v_n - 1, 1)::numeric, 1.6))::int;
    age := current_date - d;
    x := random();
    target := case
      when age > 90 then case when x < 0.06 then 'cancelled' when x < 0.17 then 'invoiced' when x < 0.23 then 'partial' when x < 0.28 then 'delivered' else 'paid' end
      when age > 45 then case when x < 0.05 then 'cancelled' when x < 0.45 then 'paid' when x < 0.65 then 'invoiced' when x < 0.75 then 'partial' when x < 0.90 then 'delivered' else 'confirmed' end
      when age > 15 then case when x < 0.05 then 'cancelled' when x < 0.15 then 'paid' when x < 0.35 then 'invoiced' when x < 0.65 then 'delivered' when x < 0.85 then 'confirmed' else 'sent' end
      else case when x < 0.40 then 'draft' when x < 0.80 then 'sent' else 'confirmed' end end;
    if i % 12 = 5 then
      select party_id, cc into cust from demo.customers(p_company) where party_id = key;
    else
      -- mostly the home market, some export
      select o.party_id, o.cc into cust from demo.customers(p_company) o
       where o.party_id <> key and (v_home < 5 or o.cc = v_cc or (i % 10) in (3, 7)) order by md5(i::text || o.idx::text) limit 1;
    end if;
    v_owner := owners[demo.rint(1, cardinality(owners))];
    v_lead := (select id from crm.lead where party_id = cust.party_id and company_id = p_company and status = 'open' and type = 'opportunity' order by id limit 1);
    if target not in ('draft','sent') then v_lead := null; end if;
    insert into sales.sales_order (company_id, party_id, owner_id, ordered_at, valid_until, client_ref, lead_id, note, extra, promised_at)
    values (p_company, cust.party_id, v_owner, demo.ts(d), d + 30,
            case when random() < 0.45 then 'PO-' || demo.rint(240000, 269999) end, v_lead,
            case when random() < 0.3 then demo.pick(array['Prices valid for 30 days. Delivery 2–3 weeks after confirmation.',
                                                          'Installation included for orders over 5,000.', 'Framework agreement pricing applied.']) end,
            case when random() < 0.25 then jsonb_build_object('delivery_instructions', demo.pick(array['Call the facility manager 30 minutes before arrival.',
                   'Loading dock at the rear of the building, max height 3.5 m.','Deliver between 7:00 and 10:00 only.','Elevator available, 4th floor.'])) else '{}' end,
            case when random() < 0.2 then demo.ts(d + 14) end)
    returning id into so;
    perform demo.dated('sales.sales_order', so, d);
    nl := demo.rint(1, 4);
    for k in 1..nl loop
      v := demo.pickb(goods);
      price := (select p.sales_price from catalog.variant va join catalog.product p on p.id = va.product_id where va.id = v);
      insert into sales.sales_order_line (order_id, variant_id, quantity, discount, sequence)
      values (so, v, case when price > 1000 then demo.rint(1, 4) when price > 200 then demo.rint(2, 12) else demo.rint(5, 40) end,
              case when random() < 0.2 then demo.pick(array['5','10','7.5'])::numeric else 0 end, k * 10);
    end loop;
    if cardinality(services) > 0 and random() < 0.35 then
      v := demo.pickb(services);
      insert into sales.sales_order_line (order_id, variant_id, quantity, sequence)
      values (so, v, case when (select p.unit_id from catalog.variant va join catalog.product p on p.id = va.product_id where va.id = v) = demo.unit('Hour') then demo.rint(4, 24) else demo.rint(1, 5) end, 100);
    end if;

    if target = 'draft' then continue; end if;
    if target = 'sent' then perform sales.order_send(so); continue; end if;
    if target = 'cancelled' then
      if random() < 0.5 then perform sales.order_send(so); end if;
      perform sales.order_cancel(so); continue;
    end if;
    perform sales.order_confirm(so);
    if target = 'confirmed' then continue; end if;
    for t in select id from inventory.transfer where group_key = 'sales.sales_order:' || so and state not in ('done','cancelled') order by id loop
      -- short on stock: the warehouse was replenished in the meantime (booked as a count correction)
      if exists (select 1 from inventory.movement m join catalog.variant va on va.id = m.variant_id join catalog.product p on p.id = va.product_id
                  where m.transfer_id = t.id and p.is_stocked and m.state <> 'reserved') then
        for sm in select m.id as movement_id, m.variant_id, m.source_location_id, m.demand_qty from inventory.movement m join catalog.variant va on va.id = m.variant_id join catalog.product p on p.id = va.product_id
                   where m.transfer_id = t.id and p.is_stocked and m.state <> 'reserved' loop
          v_tr := inventory.adjust(sm.variant_id, sm.source_location_id,
                                   coalesce((select sum(q.quantity) from inventory.stock_level q where q.variant_id = sm.variant_id and q.location_id = sm.source_location_id), 0) + sm.demand_qty + demo.rint(5, 20),
                                   null, 'Replenishment count');
          if v_tr is not null then perform demo.dated('inventory.movement', v_tr, (d - 1)::date); end if;
        end loop;
        perform inventory.transfer_confirm(t.id);
      end if;
      perform inventory.transfer_validate(t.id);
    end loop;
    if target = 'delivered' then continue; end if;
    v_inv_date := least(d + demo.rint(2, 6), current_date);
    inv := sales.order_create_invoice(so, null, false);
    update accounting.journal_entry set invoiced_on = v_inv_date, date = v_inv_date where id = inv;
    perform accounting.journal_entry_post(inv);
    perform demo.dated('accounting.journal_entry', inv, v_inv_date);
    if target = 'invoiced' then continue; end if;
    v_pay_date := greatest(least(v_inv_date + demo.rint(8, 45), current_date - 1), v_inv_date);
    if target = 'partial' then
      amt := round((select gross_total from accounting.journal_entry where id = inv) * demo.pick(array['0.3','0.5'])::numeric, 2);
      perform demo.dated('accounting.payment', accounting.register_payment(array[inv], v_bnk, amt, v_pay_date), v_pay_date);
    else
      perform demo.dated('accounting.payment', accounting.register_payment(array[inv], v_bnk, null, v_pay_date), v_pay_date);
    end if;
  end loop;

  -- a customer return of one damaged unit, refunded with a credit note
  select o.id, o.company_id, o.party_id, o.currency_id, o.name, o.invoice_party_id, b.at::date as d, (select min(m.invoiced_on) from accounting.journal_entry m where m.origin = o.name and m.type = 'customer_invoice') as inv_date
    into so_r
    from sales.sales_order o join demo.backdate b on b.entity = 'sales.sales_order' and b.entity_id = o.id
   where o.company_id = p_company and o.state = 'confirmed' and o.invoicing_status = 'invoiced' and b.at < now() - interval '60 days'
     and exists (select 1 from inventory.transfer tr where tr.group_key = 'sales.sales_order:' || o.id and tr.state = 'done')
     and exists (select 1 from accounting.journal_entry m where m.origin = o.name and m.type = 'customer_invoice' and m.payment_status = 'paid')
   order by b.at desc limit 1;
  if so_r.id is not null then
    select id into v_tr from inventory.transfer where group_key = 'sales.sales_order:' || so_r.id and state = 'done' order by id limit 1;
    select m.id, m.sales_order_line_id into sm from inventory.movement m where m.transfer_id = v_tr and m.sales_order_line_id is not null order by m.id limit 1;
    ret := inventory.transfer_return(v_tr, jsonb_build_object(sm.id::text, 1));
    perform inventory.transfer_validate(ret);
    v_date := least(so_r.inv_date + 15, current_date - 1);
    insert into accounting.journal_entry (company_id, journal_id, type, party_id, invoiced_on, date, currency_id, origin, ref, terms_note)
    values (p_company, demo.journal(p_company, 'INV'), 'customer_credit_note', so_r.invoice_party_id, v_date, v_date, so_r.currency_id, so_r.name, 'RMA-' || so_r.id, 'One unit returned, damaged on delivery.')
    returning id into cn;
    insert into accounting.journal_line (journal_entry_id, kind, name, variant_id, quantity, unit_price, discount, tax_ids)
    select cn, 'product', 'Return: ' || split_part(l.name, E'\n', 1), l.variant_id, 1, l.unit_price, l.discount, l.tax_ids from sales.sales_order_line l where l.id = sm.sales_order_line_id;
    perform accounting.journal_entry_post(cn);
    perform demo.dated('accounting.journal_entry', cn, v_date);
    perform demo.dated('accounting.payment', accounting.register_payment(array[cn], v_bnk, null, least(v_date + 3, current_date - 1)), least(v_date + 3, current_date - 1));
    perform demo.dated('inventory.transfer', ret, (v_date - 2)::date);
  end if;
  select jsonb_object_agg(state, n) into v_states from (select state, count(*) n from sales.sales_order where company_id = p_company group by state) s;
  return jsonb_build_object('orders', v_n, 'by_state', v_states,
                            'invoices', (select count(*) from accounting.journal_entry where company_id = p_company and type = 'customer_invoice' and state = 'posted'),
                            'payments', (select count(*) from accounting.payment where company_id = p_company and counterparty_kind = 'customer'),
                            'credit_notes', case when cn is null then 0 else 1 end);
end $$;
comment on function demo.seed_sales(bigint, jsonb) is 'Demo module: quotations and orders through delivery, invoice and payment, plus a customer return with its credit note.';

-- a fresh install revokes every demo function from public (99_finalize.sql)
revoke execute on function demo.st(jsonb, text, text) from public;
revoke execute on function demo.stl(jsonb, text, text[]) from public;
