-- Demo company used by the smoke tests. Runs as the database owner (RLS bypassed).
\set ON_ERROR_STOP 1
insert into core.party (id, name, country_id) overriding system value values (1,'Acme BV',1);
insert into core.company (id, name, party_id, currency_id, country_id) overriding system value values (1,'Acme BV',1,1,1);
insert into core.app_user (id, login, party_id, kind, company_id) overriding system value values (1,'system',1,'system',1);
select set_config('app.user_id','1',false), set_config('app.company_ids','1',false);
insert into core.unit (id, name, reference_unit_id, factor) overriding system value values (1,'Unit',null,1),(2,'Dozen',1,12),(3,'Hour',null,1),(4,'Day',3,8),(5,'kg',null,1);
insert into core.currency_rate (currency_id, valid_from, rate) values (2,'2020-01-01',1.25);

insert into accounting.account (id, code, name, type, is_reconcilable) overriding system value values
 (1,'400000','Customers','receivable',true),(2,'440000','Suppliers','payable',true),
 (3,'700000','Sales','income',false),(4,'600000','Purchases','expense',false),
 (5,'451000','VAT payable','current_liability',false),(6,'411000','VAT deductible','current_asset',false),
 (7,'550000','Bank','liquidity',false),(8,'499000','Suspense','current_asset',true),
 (9,'300000','Stock','current_asset',false),(10,'604000','Stock variation','cost_of_sales',false),
 (11,'570000','Cash','liquidity',false),(12,'455000','Employee payable','current_liability',true);
insert into accounting.journal (id, code, name, type, default_account_id, suspense_account_id) overriding system value values
 (1,'INV','Customer Invoices','sale',3,null),(2,'BILL','Vendor Bills','purchase',4,null),
 (3,'BNK','Bank','bank',7,8),(4,'MISC','Miscellaneous','general',null,null),(5,'CSH','Cash','cash',11,8);
update core.company set settings = '{"receivable_account_id":1,"payable_account_id":2,"income_account_id":3,"expense_account_id":4,
 "sale_journal_id":1,"purchase_journal_id":2,"misc_journal_id":4,"stock_valuation_account_id":9,"stock_variation_account_id":10,"expense_journal_id":2,"employee_payable_account_id":12}' where id = 1;
insert into accounting.tax (id, name, usage, amount) overriding system value values (1,'VAT 21%','sale',21),(2,'VAT 21% purchase','purchase',21);
insert into accounting.tax (id, name, usage, amount, tax_included) overriding system value values (3,'VAT 6% incl','sale',6,true);
insert into accounting.tax_distribution (tax_id, document_type, account_id, tags) values (1,'invoice',5,'{+54}'),(1,'refund',5,'{-54}'),(2,'invoice',6,'{+59}'),(2,'refund',6,'{-59}'),(3,'invoice',5,'{}');
insert into accounting.payment_term (id, name) overriding system value values (1,'30% now, balance 30 days');
insert into accounting.payment_term_line (term_id, sequence, amount, days) values (1,1,30,0),(1,2,70,30);

insert into core.party (id, name, is_customer, email, country_id) overriding system value values (10,'Globex',true,'ap@globex.test',1);
insert into core.party (id, name, is_supplier, country_id) overriding system value values (11,'Initech Supplies',true,1);
insert into core.party (id, name, parent_id, kind, email) overriding system value values (12,'Hank Scorpio',10,'person','hank@globex.test');
insert into catalog.category (id, name, costing_method) overriding system value values (1,'All','average');
insert into catalog.product (id, name, kind, is_stocked, category_id, unit_id, sales_price) overriding system value values
 (1,'Widget','goods',true,1,1,100),(2,'Consulting hour','service',false,1,3,150),(3,'Bolt','goods',true,1,1,2),(4,'Gadget (manufactured)','goods',true,1,1,400);
update catalog.variant set cost = 60 where product_id = 1; update catalog.variant set cost = 1 where product_id = 3;
insert into accounting.product_tax values (1,1),(1,2),(2,1),(3,2),(4,1);
do $$ declare r record; begin
  for r in select table_schema, table_name from information_schema.columns where column_name='id' and is_identity='YES' and table_schema not in ('pg_catalog','information_schema') loop
    execute format('select setval(pg_get_serial_sequence(%L,''id''), 1000)', r.table_schema||'.'||r.table_name);
  end loop; end $$;
