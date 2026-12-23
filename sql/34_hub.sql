-- =====================================================================
-- The buyers' hub: the enquiry form on /contact (client/public/hub) becomes a CRM lead.
-- Gateway plumbing like core.signin_start: callable by the API role with no user, never published as an action.
-- =====================================================================

create function web.enquiry_submit(p_name text, p_email text, p_message text, p_company_name text default null, p_seats int default null,
                                   p_page text default null, p_lang text default null, p_site_id bigint default null) returns jsonb
language plpgsql security definer set search_path = web, crm, core, pg_temp set app.action = 'on' as $$
declare s web.site; v_lead bigint; v_n int; v_company bigint; v_team bigint; v_owner bigint; v_text text;
begin
  if coalesce(trim(p_name), '') = '' or length(p_name) > 200 then perform core.fail('name_required', 'tell us your name', null, 'name'); end if;
  if p_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' or length(p_email) > 254 then perform core.fail('email_invalid', 'not a valid e-mail address', null, 'email'); end if;
  if coalesce(trim(p_message), '') = '' or length(p_message) > 5000 then perform core.fail('message_required', 'write a message (up to 5,000 characters)', null, 'message'); end if;
  if p_seats is not null and (p_seats < 1 or p_seats > 500) then perform core.fail('seats_invalid', 'the number of people is between 1 and 500', null, 'seats'); end if;
  -- per address, per hour, whatever the page: the gateway caps per client address on top
  select count(*) into v_n from crm.lead where email = p_email::citext and source = 'hub' and created_at > now() - interval '1 hour';
  if v_n >= 3 then perform core.fail('too_many_messages', 'we already have your messages; we will be in touch'); end if;
  if p_site_id is not null then
    s := web.site_of(p_site_id);
    v_company := s.company_id; v_team := s.team_id; v_owner := s.owner_id;
  end if;
  v_text := trim(p_message)
         || case when p_seats is not null then E'\n\nPeople: ' || p_seats else '' end
         || case when p_page is not null then E'\nPage: ' || left(p_page, 200) else '' end;
  insert into crm.lead (type, name, company_id, team_id, owner_id, contact_name, company_name, email, description, source, medium, lang, site_id)
  values ('lead', left(coalesce(nullif(trim(p_company_name), ''), trim(p_name)) || ' — enquiry from the site', 200), v_company, v_team, v_owner,
          trim(p_name), nullif(trim(p_company_name), ''), p_email, v_text, 'hub', 'contact-form', nullif(left(p_lang, 5), ''), s.id)
  returning id into v_lead;
  perform core.emit('crm.lead.captured', 'crm.lead', v_lead, jsonb_build_object('source', 'hub', 'page', p_page), v_company);
  return jsonb_build_object('received', true);
end $$;
comment on function web.enquiry_submit(text, text, text, text, int, text, text, bigint) is
  'The enquiry form of the buyers'' hub (POST /contact): a CRM lead with source hub for the site''s company and sales team when a site is given, else a shared lead for the platform administrators; at most 3 messages per address per hour. Gateway plumbing, not an action.';
revoke execute on function web.enquiry_submit(text, text, text, text, int, text, text, bigint) from public;
grant execute on function web.enquiry_submit(text, text, text, text, int, text, text, bigint) to erp_api;
