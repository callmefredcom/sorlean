-- Order approval, an example add-on: a sales order above its company's threshold cannot be confirmed until a sales
-- manager approves it. Everything lives in the add-on's own schema; SORlean's objects are only used, never changed:
--   * a hook on the event sales.sales_order.confirmed (core.hook rows are data: they survive SORlean upgrades),
--   * core.fail for the refusal, core.require_row / core.perm_scope for the permission, core.emit for its own event.
-- Applied by server/bootstrap.py after SORlean's own migrations, recorded in public.sorlean_addon_migration.
create schema approval;
comment on schema approval is 'Add-on order_approval: approval of large sales orders.';

create table approval.threshold (
  company_id bigint primary key references core.company on delete cascade,
  amount     numeric not null check (amount > 0)
);
comment on table approval.threshold is 'Orders of a company whose untaxed total exceeds amount need an approval before confirmation.';

create table approval.decision (
  order_id    bigint primary key references sales.sales_order on delete cascade,
  approved_by bigint not null references core.app_user,
  approved_at timestamptz not null default now()
);
comment on table approval.decision is 'A sales manager''s approval of one order.';

-- runs inside core.emit, in the confirming transaction: raising refuses the confirmation and rolls it back
create function approval.check_order(p_order_id bigint, p_payload jsonb) returns void language plpgsql as $$
declare o record; v_limit numeric;
begin
  select id, name, company_id, net_total into o from sales.sales_order where id = p_order_id;
  select amount into v_limit from approval.threshold where company_id = o.company_id;
  if v_limit is not null and o.net_total > v_limit and not exists (select 1 from approval.decision where order_id = o.id) then
    perform core.fail('approval_required', format('%s is over the approval threshold of %s', coalesce(o.name, 'the order'), v_limit),
                      format('A sales manager approves it first: POST /approval/orders/%s/approve.', o.id));
  end if;
end $$;
insert into core.hook (topic, handler, sequence) values ('sales.sales_order.confirmed', 'approval.check_order', 1);

create function approval.order_approve(p_order_id bigint) returns void language plpgsql security definer
set search_path = pg_catalog, public set app.action = 'on' as $$
begin
  perform core.require_row('sales.sales_order', p_order_id, 'write');
  if core.perm_scope('sales', 'write') is distinct from 'all' and not core.is_maintenance() then
    raise exception using errcode = '42501', message = 'permission denied: only a sales manager approves orders';
  end if;
  insert into approval.decision (order_id, approved_by) values (p_order_id, core.uid()) on conflict do nothing;
  perform core.emit('approval.order.approved', 'sales.sales_order', p_order_id);
end $$;

grant usage on schema approval to erp_api;
revoke execute on function approval.check_order(bigint, jsonb), approval.order_approve(bigint) from public;
grant execute on function approval.order_approve(bigint) to erp_api;
