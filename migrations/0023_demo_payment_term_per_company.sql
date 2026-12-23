-- demo.payment_term finds or creates a payment term within the request's company, so every company provisioned (the
-- setup wizard, the living company) has terms of its own and is purged on its own (tests/alive.py).
create or replace function demo.payment_term(p_name text, p_note text, p_lines jsonb) returns bigint language plpgsql as $$
declare v bigint;
begin
  select id into v from accounting.payment_term where name = p_name and company_id is not distinct from core.company_id();   -- the company's own
  if v is null then
    insert into accounting.payment_term (name, note) values (p_name, p_note) returning id into v;
    insert into accounting.payment_term_line (term_id, sequence, amount, days, end_of_month)
    select v, ordinality, (l ->> 'amount')::numeric, (l ->> 'days')::int, coalesce((l ->> 'eom')::boolean, false) from jsonb_array_elements(p_lines) with ordinality l(l, ordinality);
  end if;
  return v;
end $$;
