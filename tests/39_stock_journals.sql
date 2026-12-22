\set ON_ERROR_STOP 1
-- Stock journals per site: a perpetual stock entry goes to its site's stock journal, else the company's stock journal,
-- else the miscellaneous journal; a site's journal is a general journal of its company.
-- (Sites posting at the same moment: tests/concurrency.py.)
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false) \g /dev/null
create or replace function pg_temp.eq(a anyelement, b anyelement, msg text) returns void language plpgsql as $$
begin if a is distinct from b then raise exception 'ASSERT % : got %, expected %', msg, a, b; end if; raise notice 'ok  %', msg; end $$;
create or replace function pg_temp.denied(p_sql text, p_code text, msg text) returns void language plpgsql as $$
declare v_code text;
begin
  begin execute p_sql; exception when others then get stacked diagnostics v_code = pg_exception_detail; if v_code = '' then v_code := sqlstate; end if; end;
  if v_code is distinct from p_code then raise exception 'ASSERT % : code %, expected %', msg, coalesce(v_code, 'success'), p_code; end if;
  raise notice 'ok  %', msg;
end $$;

-- two sites, a product valued perpetually, a stock journal for one site and one for the company
insert into inventory.warehouse (name, code) values ('Stock site A', 'SJA'), ('Stock site B', 'SJB');
select id as wa, stock_location_id as la from inventory.warehouse where code = 'SJA' \gset
select id as wb, stock_location_id as lb from inventory.warehouse where code = 'SJB' \gset
insert into catalog.category (name, costing_method, valuation) values ('Stock journals', 'standard', 'perpetual') returning id as cat \gset
insert into accounting.category_account (category_id, company_id, stock_valuation_account_id, stock_variation_account_id)
select :cat, 1, (select id from accounting.account where company_id = 1 and code = '700000'), (select id from accounting.account where company_id = 1 and code = '550000');
insert into catalog.product (name, kind, is_stocked, category_id, sales_price, unit_id)
select 'Stock journal widget', 'goods', true, :cat, 10, unit_id from catalog.product where is_stocked order by id limit 1 returning id as prod \gset
select id as v from catalog.variant where product_id = :prod \gset
update catalog.variant set cost = 4 where id = :v;
insert into accounting.journal (company_id, code, name, type) values (1, 'STA', 'Stock site A', 'general') returning id as ja \gset
insert into accounting.journal (company_id, code, name, type) values (1, 'STK', 'Stock', 'general') returning id as jc \gset

-- nothing set: the miscellaneous journal, as before
select inventory.adjust(:v, :la, 5) as m0 \gset
select pg_temp.eq((select j.code from accounting.journal_entry m join accounting.journal j on j.id = m.journal_id
                    where m.id = (select journal_entry_id from inventory.movement where id = :m0)), 'MISC',
                  'with no stock journal set, a stock entry goes to the miscellaneous journal');

-- a site's journal, then the company's
update inventory.warehouse set stock_journal_id = :ja where id = :wa;
update core.company set settings = settings || jsonb_build_object('stock_journal_id', :jc) where id = 1;
select inventory.adjust(:v, :la, 8) as ma \gset
select inventory.adjust(:v, :lb, 3) as mb \gset
select pg_temp.eq((select (j.code, m.state, m.name like 'STA/%') from accounting.journal_entry m join accounting.journal j on j.id = m.journal_id
                    where m.id = (select journal_entry_id from inventory.movement where id = :ma)), ('STA'::text, 'posted'::text, true),
                  'site A''s stock entry is posted and numbered in site A''s journal');
select pg_temp.eq((select j.code from accounting.journal_entry m join accounting.journal j on j.id = m.journal_id
                    where m.id = (select journal_entry_id from inventory.movement where id = :mb)), 'STK',
                  'site B, without a journal of its own, takes the company''s stock journal');
select inventory.adjust(:v, :la, 2) as mout \gset
select pg_temp.eq((select (j.code, (select sum(debit) from accounting.journal_line where journal_entry_id = m.id)) from accounting.journal_entry m join accounting.journal j on j.id = m.journal_id
                    where m.id = (select journal_entry_id from inventory.movement where id = :mout)), ('STA'::text, 24::numeric),
                  'goods leaving site A are booked in its journal too (6 units at 4)');
select pg_temp.eq(inventory.stock_journal(1, null), :jc::bigint, 'with no site (a landed cost, a bill''s price difference), the company''s stock journal');
update core.company set settings = settings - 'stock_journal_id' where id = 1;
select pg_temp.eq(inventory.stock_journal(1, :wb), 4::bigint, 'and without it, the miscellaneous journal again');

-- what a site's journal may be
select pg_temp.denied(format('update inventory.warehouse set stock_journal_id = 1 where id = %s', :wb), 'stock_journal_invalid', 'a sales journal is refused');
insert into core.party (name, kind) values ('Stock Other Co', 'company') returning id as op \gset
insert into core.company (name, party_id, currency_id, country_id) values ('Stock Other Co', :op, 1, 1) returning id as oc \gset
insert into accounting.journal (company_id, code, name, type) values (:oc, 'STO', 'Another company''s stock', 'general') returning id as jo \gset
select pg_temp.denied(format('update inventory.warehouse set stock_journal_id = %s where id = %s', :jo, :wb),
                      'stock_journal_invalid', 'so is another company''s journal');

-- who may set it
insert into core.party (name, kind, company_id) values ('Stock Reader', 'person', 1) returning id as rp \gset
insert into core.app_user (login, party_id, kind, company_id) values ('stock.reader', :rp, 'internal', 1) returning id as ru \gset
insert into core.user_role (user_id, role_id) select :ru, id from core.role where code = 'employee';
select core.api_key_create(:ru, 'stock journals') as k \gset
begin;
select coalesce(x ->> 'db_role', 'erp_api') as dbr from core.begin_request(:'k', null) x \gset
set local role :"dbr";
update inventory.warehouse set stock_journal_id = :ja where id = :wb;
commit;
select pg_temp.eq((select stock_journal_id from inventory.warehouse where id = :wb), null::bigint, 'someone without inventory rights cannot change a site''s journal (the site is out of their sight)');
