-- =====================================================================
-- SORlean · 04_crm — campaigns (attribution), sales teams, leads and
-- opportunities.
-- =====================================================================

create table marketing.campaign (
  like core._base including all,
  name       text not null,
  owner_id   bigint references core.app_user,
  stage_id   bigint references core.stage,
  company_id bigint references core.company default core.company_id(),
  starts_on  date,
  ends_on    date,
  budget     numeric,
  active     boolean not null default true
);
comment on table marketing.campaign is 'Marketing campaign used for attribution: leads, orders, mailings and link clicks point to it. Source and medium are core.lookup codes (scopes marketing.source, marketing.medium).';
comment on column marketing.campaign.company_id is 'Company whose campaign it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';

create table crm.team (
  like core._base including all,
  name       text not null,
  company_id bigint references core.company default core.company_id(),
  owner_id   bigint references core.app_user,
  uses_leads  boolean not null default false,
  uses_opportunities boolean not null default true,
  invoiced_target numeric,
  auto_assigns boolean not null default false,
  assignment_filter jsonb,
  sequence   int not null default 10,
  active     boolean not null default true
);
comment on table crm.team is 'Sales team (also used by POS, e-commerce and live chat to group revenue). owner_id is the team leader.';
comment on column crm.team.company_id is 'Company whose team it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';

create table crm.team_member (
  like core._base including all,
  team_id  bigint not null references crm.team on delete cascade,
  user_id  bigint not null references core.app_user on delete cascade,
  assignment_max int not null default 30,
  assignment_filter jsonb,
  active   boolean not null default true,
  unique (team_id, user_id)
);
comment on table crm.team_member is 'Salesperson in a team with their monthly lead-assignment capacity.';

create table crm.lead (
  like core._base including all,
  name       text not null,
  type       text not null default 'opportunity' check (type in ('lead','opportunity')),
  company_id bigint default core.company_id() references core.company,
  owner_id   bigint references core.app_user,
  team_id    bigint references crm.team,
  stage_id   bigint references core.stage,
  priority   smallint not null default 0 check (priority between 0 and 3),
  party_id bigint references core.party,
  contact_name text,
  company_name text,
  job_title  text,
  email      citext,
  phone      text,
  website    text,
  street     text, street2 text, zip text, city text,
  region_id   bigint references core.region,
  country_id bigint references core.country,
  lang       text,
  description text,
  expected_revenue  numeric not null default 0,
  recurring_revenue numeric not null default 0,
  recurring_months  int,
  probability numeric not null default 10 check (probability between 0 and 100),
  deadline_on date,
  opened_at    timestamptz,
  converted_at timestamptz,
  closed_at    timestamptz,
  status     text not null default 'open' check (status in ('open','won','lost')),
  lost_reason text,
  campaign_id bigint references marketing.campaign,
  source     text,
  medium     text,
  referred_by text,
  assigned_party_id bigint references core.party,
  active     boolean not null default true,
  deleted_at timestamptz
);
comment on table crm.lead is 'Sales lead (unqualified) or opportunity (qualified, in the pipeline). Stages are core.stage rows with scope crm.lead. | flags: audited';
comment on column crm.lead.deleted_at is 'When the row was moved to the trash (server set). NULL = live.';
comment on column crm.lead.status is '[action-only] open -> won (crm.lead_won) or lost (crm.lead_lost).';
comment on column crm.lead.probability is 'Estimated chance of winning, 0-100; set to 100/0 when won/lost.';
comment on column crm.lead.lost_reason is 'core.lookup code, scope crm.lost_reason.';
comment on column crm.lead.owner_id is 'Salesperson.';
create index on crm.lead (company_id, type, status, stage_id);
create index on crm.lead (email);

create view crm.pipeline with (security_invoker = true) as
  select l.id, l.company_id, l.team_id, l.owner_id, l.stage_id, s.name as stage, l.type, l.status, l.party_id,
         l.expected_revenue, round(l.expected_revenue * l.probability / 100.0, 2) as prorated_revenue,
         l.recurring_revenue, case when l.recurring_months > 0 then round(l.recurring_revenue / l.recurring_months, 2) end as recurring_monthly,
         l.created_at, l.opened_at, l.closed_at, l.deadline_on, l.campaign_id, l.source, l.medium,
         extract(epoch from coalesce(l.closed_at, now()) - l.created_at) / 86400.0 as age_days,
         (select min(a.due_on) from comms.activity a where a.entity = 'crm.lead' and a.entity_id = l.id and a.state = 'planned') as next_activity_date
    from crm.lead l left join core.stage s on s.id = l.stage_id
   where l.active;
comment on view crm.pipeline is 'Open and closed opportunities with prorated revenue, age and next activity, for pipeline analysis and forecasts.';

-- ---------------------------------------------------------------------
create function crm.lead_convert(p_lead_id bigint, p_party_id bigint default null, p_owner_id bigint default null, p_team_id bigint default null)
returns bigint language plpgsql set app.action = 'on' as $$
declare l crm.lead; v_party bigint := p_party_id; v_company bigint;
begin
  perform core.require_row('crm.lead', p_lead_id, 'write');
  select * into l from crm.lead where id = p_lead_id for update;
  if not found then perform core.fail('not_found', format('lead %s not found', p_lead_id)); end if;
  v_party := coalesce(v_party, l.party_id);
  if v_party is null and l.email is not null then
    -- a contact of the lead's own company, or a shared one: never another company's (this runs with definer rights)
    select id into v_party from core.party where email = l.email and active and (company_id is null or company_id = l.company_id)
     order by company_id nulls last, parent_id nulls first limit 1;
  end if;
  if v_party is null then
    if l.company_name is not null then
      insert into core.party (name, kind, email, phone, website, street, street2, zip, city, region_id, country_id, is_customer, owner_id, company_id)
      values (l.company_name, 'company', case when l.contact_name is null then l.email end, l.phone, l.website, l.street, l.street2, l.zip, l.city, l.region_id, l.country_id, true, l.owner_id, l.company_id)
      returning id into v_company;
    end if;
    if l.contact_name is not null or v_company is null then
      insert into core.party (name, kind, parent_id, email, phone, job_title, street, zip, city, country_id, is_customer, owner_id, company_id)
      values (coalesce(l.contact_name, l.name), 'person', v_company, l.email, l.phone, l.job_title, l.street, l.zip, l.city, l.country_id, true, l.owner_id, l.company_id)
      returning id into v_party;
    else
      v_party := v_company;
    end if;
  end if;
  update crm.lead set type = 'opportunity', party_id = v_party, converted_at = coalesce(converted_at, now()),
         opened_at = coalesce(opened_at, now()),
         owner_id = coalesce(p_owner_id, owner_id, core.uid()), team_id = coalesce(p_team_id, team_id),
         stage_id = coalesce(stage_id, (select id from core.stage where scope = 'crm.lead' and active order by sequence, id limit 1))
   where id = p_lead_id;
  perform core.emit('crm.lead.converted', 'crm.lead', p_lead_id, jsonb_build_object('party_id', v_party), l.company_id);
  return v_party;
end $$;
comment on function crm.lead_convert(bigint, bigint, bigint, bigint) is '@action Qualify a lead into an opportunity. Links it to p_party_id, or to an existing party with the same e-mail (of the lead''s company, or shared), or creates the company/contact from the lead''s details in the lead''s company. Returns the party id. [when status in (open)]';

create function crm.lead_won(p_lead_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare l crm.lead;
begin
  perform core.require_row('crm.lead', p_lead_id, 'write');
  update crm.lead set status = 'won', probability = 100, closed_at = now(),
         stage_id = coalesce((select id from core.stage where scope = 'crm.lead' and is_won order by sequence limit 1), stage_id)
   where id = p_lead_id and status = 'open' returning * into l;
  if not found then perform core.fail('lead_closed', 'lead does not exist or is already won/lost'); end if;
  perform core.emit('crm.lead.won', 'crm.lead', p_lead_id, jsonb_build_object('expected_revenue', l.expected_revenue), l.company_id);
end $$;
comment on function crm.lead_won(bigint) is '@action Mark an open opportunity as won (probability 100, moved to the won stage). [when status in (open)]';

create function crm.lead_lost(p_lead_id bigint, p_reason text default null, p_note text default null) returns void language plpgsql set app.action = 'on' as $$
declare l crm.lead;
begin
  perform core.require_row('crm.lead', p_lead_id, 'write');
  update crm.lead set status = 'lost', probability = 0, closed_at = now(), lost_reason = p_reason, active = false
   where id = p_lead_id and status = 'open' returning * into l;
  if not found then perform core.fail('lead_closed', 'lead does not exist or is already won/lost'); end if;
  if p_note is not null then perform core.trust_begin(); perform comms.post_message('crm.lead', p_lead_id, p_note, 'note'); perform core.trust_end(); end if;
  perform core.emit('crm.lead.lost', 'crm.lead', p_lead_id, jsonb_build_object('reason', p_reason), l.company_id);
end $$;
comment on function crm.lead_lost(bigint, text, text) is '@action Mark an open lead/opportunity as lost with a reason code (core.lookup scope crm.lost_reason) and archive it. [when status in (open)]';

create function crm.lead_reopen(p_lead_id bigint) returns void language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('crm.lead', p_lead_id, 'write');
  update crm.lead set status = 'open', active = true, closed_at = null, lost_reason = null, probability = 10 where id = p_lead_id and status <> 'open';
  if not found then perform core.fail('lead_open', 'lead does not exist or is already open'); end if;
end $$;
comment on function crm.lead_reopen(bigint) is '@action Restore a won or lost lead to the open pipeline. [when status in (won, lost)]';

create function crm.assign_leads(p_team_id bigint default null) returns int language plpgsql as $$
declare l record; v_user bigint; n int := 0;
begin
  perform core.require('crm', 'write');
  if p_team_id is not null then perform core.require_row('crm.team', p_team_id, 'write'); end if;
  for l in select id, team_id from crm.lead
            where owner_id is null and status = 'open' and active and team_id is not null
              and (p_team_id is null or team_id = p_team_id)
              and (core.is_maintenance() or core.is_trusted() or company_id is null or company_id = any(core.company_ids())) order by priority desc, created_at for update skip locked loop
    select tm.user_id into v_user
      from crm.team_member tm join crm.team t on t.id = tm.team_id and t.auto_assigns
     where tm.team_id = l.team_id and tm.active
       and (select count(*) from crm.lead x where x.owner_id = tm.user_id and x.opened_at > now() - interval '30 days') < tm.assignment_max
     order by (select count(*) from crm.lead x where x.owner_id = tm.user_id and x.opened_at > now() - interval '30 days')::numeric / greatest(tm.assignment_max, 1), tm.id
     limit 1;
    continue when v_user is null;
    update crm.lead set owner_id = v_user, opened_at = now() where id = l.id;
    n := n + 1;
  end loop;
  return n;
end $$;
comment on function crm.assign_leads(bigint) is '@action Distribute the unassigned open leads of the request''s companies to team members, least-loaded first, within each member''s 30-day capacity. Returns the number of leads assigned.';
