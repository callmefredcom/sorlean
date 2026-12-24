-- =====================================================================
-- SORlean · 03_accounting — double-entry ledger, invoices and bills,
-- taxes, payments, bank reconciliation, analytics, online payments.
-- One table pair (journal_entry + journal_line) holds every journal entry;
-- everything derived (tax lines, receivable lines, totals, residuals)
-- is maintained by the database.
-- =====================================================================

create table accounting.account (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  code       text not null,
  name       text not null,
  type       text not null check (type in (
               'receivable','liquidity','current_asset','non_current_asset','prepaid_expense','fixed_asset',
               'payable','credit_card','current_liability','non_current_liability',
               'equity','current_year_result','income','other_income',
               'expense','other_expense','depreciation','cost_of_sales','memorandum')),
  is_reconcilable boolean not null default false,
  currency_id bigint references core.currency,
  tags       text[] not null default '{}',
  note       text,
  active     boolean not null default true,
  unique (company_id, code)
);
comment on table accounting.account is 'General ledger account of one company''s chart of accounts. | flags: audited';
comment on column accounting.account.is_reconcilable is 'Lines on this account can be matched against each other (always true for receivable/payable).';
comment on column accounting.account.tags is 'Free reporting tags used by financial report lines.';
comment on column accounting.account.company_id is 'Company whose chart of accounts the account belongs to (default: the request''s company).';
comment on column accounting.account.code is 'Account number in the chart of accounts, unique per company; statutory statements and rules match on its leading digits.';
comment on column accounting.account.name is 'Account name as shown in the chart and on reports.';
comment on column accounting.account.type is 'Nature of the account: receivable and payable (party accounts whose lines are matched against payments), liquidity and credit_card (bank, cash and card accounts), current_asset, non_current_asset, prepaid_expense and fixed_asset (other assets), current_liability and non_current_liability (other debts), equity and current_year_result (equity), income, other_income, expense, other_expense, depreciation and cost_of_sales (profit and loss), memorandum (off balance sheet). Statements place accounts by it.';
comment on column accounting.account.currency_id is 'Currency a bank or card account is kept in when it is not the company''s: its balance is revalued at the closing rate at period end. NULL = company currency.';
comment on column accounting.account.note is 'Free note for the accountant about what is booked on the account.';
comment on column accounting.account.active is 'Whether the account can still be used on new lines; an archived account (false) blocks posting and keeps its history.';

create function accounting.setting_id(p_company_id bigint, p_key text) returns bigint language sql stable as
$$ select (settings ->> p_key)::bigint from core.company where id = p_company_id $$;
comment on function accounting.setting_id(bigint, text) is 'Reads an id-valued company setting, e.g. receivable_account_id, sale_journal_id.';

create table accounting.journal (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  code       text not null,
  name       text not null,
  type       text not null check (type in ('sale','purchase','cash','bank','credit','general')),
  default_account_id  bigint references accounting.account,
  suspense_account_id bigint references accounting.account,
  profit_account_id   bigint references accounting.account,
  loss_account_id     bigint references accounting.account,
  currency_id bigint references core.currency,
  bank_account_id bigint references core.party_bank_account,
  hash_chain boolean not null default false,
  sequence   int not null default 10,
  active     boolean not null default true,
  unique (company_id, code),
  book_id    bigint,
  last_integrity_hash text,
  integrity_seq bigint not null default 0
);
comment on column accounting.journal.book_id is 'Adjustment book the journal belongs to (accounting.book): its entries only count in that book''s reports, never in the statutory books. Empty: a statutory journal.';
comment on table accounting.journal is 'Book in which entries are recorded and numbered: sales, purchases, bank, cash, miscellaneous.';

-- Adjustment books: a second set of figures (IFRS next to local GAAP, group reporting) kept as adjustments on top of the
-- statutory books. Entries in a book's journals count only in that book's reports (p_book); statutory reports, closing,
-- the VAT return and the French audit file never see them.
create table accounting.book (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  code       text not null,
  name       text not null,
  description text,
  unique (company_id, code)
);
comment on table accounting.book is 'An adjustment book (e.g. IFRS): its journals (accounting.journal.book_id) hold the adjustments that turn the statutory figures into this book''s. Reports given p_book show statutory entries plus that book''s. | flags: audited';
comment on column accounting.book.company_id is 'Company whose adjustment book it is (default: the request''s company).';
comment on column accounting.book.code is 'Short code of the book, unique per company (e.g. IFRS).';
comment on column accounting.book.name is 'Name of the book (e.g. IFRS adjustments, Group reporting).';
comment on column accounting.book.description is 'What the book''s adjustments are for and which standard they restate the statutory figures to.';
alter table accounting.journal add foreign key (book_id) references accounting.book;
comment on column accounting.journal.default_account_id is 'Income/expense default for sale/purchase journals; the liquidity account for bank/cash journals.';
comment on column accounting.journal.hash_chain is 'Chain posted entries with a SHA-256 hash (inalterability requirement in some countries). accounting.integrity_check verifies the chain.';
comment on column accounting.journal.last_integrity_hash is '[action-only] Hash of the last entry chained in this journal: the next one posted chains from it.';
comment on column accounting.journal.integrity_seq is '[action-only] How many entries the journal''s hash chain holds (the integrity_seq of the last one).';
comment on column accounting.journal.company_id is 'Company whose journal it is (default: the request''s company).';
comment on column accounting.journal.code is 'Short code of the journal, unique per company (e.g. SAL, PUR, BNK); the prefix of the numbers of its entries.';
comment on column accounting.journal.name is 'Name of the journal (e.g. Customer invoices, Main bank account).';
comment on column accounting.journal.type is 'What the journal records: sale (customer invoices and credit notes), purchase (vendor bills and refunds), bank and cash (money accounts: payments and statement lines go through them), credit (a credit card account), general (miscellaneous entries). Lock dates and payments depend on it.';
comment on column accounting.journal.suspense_account_id is 'Bank and cash journals: account taking the part of a statement line matched to nothing when no write-off account is given, and a POS cash difference when no profit or loss account is set.';
comment on column accounting.journal.profit_account_id is 'Cash journals: account credited with the cash surplus found when a POS session is closed.';
comment on column accounting.journal.loss_account_id is 'Cash journals: account debited with the cash shortage found when a POS session is closed.';
comment on column accounting.journal.currency_id is 'Currency of a bank or cash account kept in another currency than the company''s; statement lines without a currency are in it. NULL = company currency.';
comment on column accounting.journal.bank_account_id is 'Bank journals: the company''s own bank account (IBAN) the journal books. Checked against imported statements; the company''s account in SEPA files, bank feeds and e-invoices.';
comment on column accounting.journal.sequence is 'Order of the journals in lists (lowest first); the first active bank journal with a bank account is the company''s main one, printed on e-invoices.';
comment on column accounting.journal.active is 'Whether the journal can still take new entries; false archives it and keeps its entries.';

create table accounting.tax (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text not null,
  label      text,
  usage      text not null default 'sale' check (usage in ('sale','purchase','none')),
  computation text not null default 'percent' check (computation in ('percent','fixed','gross_percent','group')),
  amount     numeric not null default 0,
  tax_included boolean not null default false,
  affects_later_taxes boolean not null default false,
  affected_by_earlier_taxes    boolean not null default true,
  child_tax_ids bigint[] not null default '{}',
  tax_group  text not null default 'Taxes',
  tax_point text not null default 'invoice' check (tax_point in ('invoice','payment')),
  transition_account_id bigint references accounting.account,
  scope      text check (scope in ('goods','service')),
  base_tags_invoice text[] not null default '{}',
  base_tags_refund  text[] not null default '{}',
  country_id bigint references core.country,
  legal_notes text,
  sequence   int not null default 10,
  active     boolean not null default true,
  unique (company_id, name, usage)
);
comment on table accounting.tax is 'A tax rate and how it is computed. computation: percent of base, fixed per unit, gross_percent (tax included as base/(1-rate)), or group of child taxes.';
comment on column accounting.tax.child_tax_ids is 'Taxes a group tax applies together. [references accounting.tax]';
comment on column accounting.tax.affects_later_taxes is 'Following taxes (by sequence) are computed on base + this tax.';
comment on column accounting.tax.tax_point is 'When the tax becomes due: invoice, or payment (cash basis: the tax waits on transition_account_id and moves, with its report tags, to the final account in proportion to each payment).';
comment on column accounting.tax.transition_account_id is 'Cash-basis taxes (tax_point payment): account holding the tax between invoice and payment. Required for those taxes.';
comment on column accounting.tax.base_tags_invoice is 'Tax-report grid tags put on the base line of invoices.';
comment on column accounting.tax.company_id is 'Company whose tax it is (default: the request''s company).';
comment on column accounting.tax.name is 'Name of the tax, unique per company and usage (e.g. VAT 21%).';
comment on column accounting.tax.label is 'Short label printed on invoices instead of the name (e.g. 21%); NULL = the name.';
comment on column accounting.tax.usage is 'Side the tax applies to: sale (customer invoices and credit notes), purchase (vendor bills and refunds), none (not proposed by default, e.g. the child of a group tax).';
comment on column accounting.tax.computation is 'How the amount is computed: percent (a percentage of the base), fixed (an amount per unit times the quantity), gross_percent (a percentage of the price including the tax, base/(1-rate)), group (applies the child taxes together).';
comment on column accounting.tax.amount is 'Rate in percent (0-100) for percent and gross_percent, amount per unit in the document currency for fixed, unused for group. Negative for a withholding tax.';
comment on column accounting.tax.tax_included is 'Whether unit prices on the lines already include this tax; the base is then solved from the price.';
comment on column accounting.tax.affected_by_earlier_taxes is 'Whether earlier taxes in the sequence that affect later taxes are added to this tax''s base (a tax on tax).';
comment on column accounting.tax.tax_group is 'Group the tax is shown under on documents and reports, so that taxes of one group read as one total (e.g. VAT, Excise); default Taxes.';
comment on column accounting.tax.scope is 'What the tax is meant for: goods or service; NULL = both. Informational, helps pick the right tax on a product.';
comment on column accounting.tax.base_tags_refund is 'VAT return grid tags put on the base line of credit notes and refunds (base_tags_invoice for invoices).';
comment on column accounting.tax.country_id is 'Country whose VAT the tax is (set by the localisation pack); NULL = not tied to a country.';
comment on column accounting.tax.legal_notes is 'Legal mention the tax requires on the invoice (exemption article, reverse charge ...); also gives the e-invoice its exemption reason and tax category.';
comment on column accounting.tax.sequence is 'Order in which the taxes of a line are computed and shown (lowest first); matters for taxes affecting later ones.';
comment on column accounting.tax.active is 'Whether the tax can still be put on new lines and is proposed by default; false archives it.';

create table accounting.tax_distribution (
  like core._base including all,
  tax_id      bigint not null references accounting.tax on delete cascade,
  document_type text not null check (document_type in ('invoice','refund')),
  factor_percent numeric not null default 100,
  account_id  bigint references accounting.account,
  tags        text[] not null default '{}'
);
comment on table accounting.tax_distribution is 'Where the tax amount is booked: share (factor_percent), account and tax-report tags, separately for invoices and refunds. No account = same account as the taxed line (non-deductible).';
comment on column accounting.tax_distribution.tax_id is 'Tax whose amount the row distributes; removed with it.';
comment on column accounting.tax_distribution.document_type is 'Which documents the row applies to: invoice (invoices, bills and receipts) or refund (credit notes).';
comment on column accounting.tax_distribution.factor_percent is 'Share of the tax amount booked by this row, in percent (100 = all of it); several rows can split a tax, a negative share books a reverse-charge counterpart.';
comment on column accounting.tax_distribution.account_id is 'Account the share is booked on; NULL = the same account as the taxed line (non-deductible tax added to the cost).';
comment on column accounting.tax_distribution.tags is 'VAT return grid tags put on the tax line booked from this row.';

create table accounting.tax_regime (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text not null,
  applies_automatically boolean not null default false,
  requires_vat_number boolean not null default false,
  country_id bigint references core.country,
  country_group text,
  zip_from   text,
  zip_to     text,
  foreign_vat text,
  note       text,
  sequence   int not null default 10,
  active     boolean not null default true
);
comment on table accounting.tax_regime is 'Tax/account mapping applied for a class of parties (e.g. intra-EU B2B, export).';
comment on column accounting.tax_regime.company_id is 'Company whose regime it is (default: the request''s company).';
comment on column accounting.tax_regime.name is 'Name of the regime (e.g. Intra-Community B2B, Export).';
comment on column accounting.tax_regime.applies_automatically is 'Whether the regime is detected from the party''s country, VAT number and postal code when a document is created; false = chosen by hand only.';
comment on column accounting.tax_regime.requires_vat_number is 'Whether automatic detection needs the party to have a VAT number and be in another country than the company (intra-Community B2B).';
comment on column accounting.tax_regime.country_id is 'Country of the delivery address the regime applies to; NULL = any country, or the country group.';
comment on column accounting.tax_regime.country_group is 'Group of countries (core.country.groups, e.g. eu) the regime applies to when no single country is set; NULL = any.';
comment on column accounting.tax_regime.zip_from is 'Start of the range of postal codes the regime applies to, with zip_to (regions taxed differently); NULL = any postal code.';
comment on column accounting.tax_regime.zip_to is 'End of the range of postal codes the regime applies to, with zip_from.';
comment on column accounting.tax_regime.foreign_vat is 'VAT number the company is registered under in the regime''s country (a foreign registration); NULL = none. Informational, nothing in the database reads it yet.';
comment on column accounting.tax_regime.note is 'Note on the regime: what it covers and its legal basis; the localisation pack fills it for the regimes it creates.';
comment on column accounting.tax_regime.sequence is 'Order of the regimes in lists and the tie-breaker of automatic detection when several match equally (lowest first).';
comment on column accounting.tax_regime.active is 'Whether the regime can still be chosen or detected; false archives it.';

create table accounting.tax_regime_rule (
  like core._base including all,
  tax_regime_id bigint not null references accounting.tax_regime on delete cascade,
  kind        text not null check (kind in ('tax','account')),
  source_id   bigint not null,
  target_id   bigint,
  unique (tax_regime_id, kind, source_id, target_id)
);
comment on table accounting.tax_regime_rule is 'Replacement rule of a tax regime: source tax -> target tax (NULL = no tax), or source account -> target account.';
comment on column accounting.tax_regime_rule.tax_regime_id is 'Tax regime the rule belongs to; removed with it.';
comment on column accounting.tax_regime_rule.kind is 'What the rule replaces: tax (source and target are accounting.tax ids) or account (accounting.account ids).';
comment on column accounting.tax_regime_rule.source_id is 'Tax or account (by kind) the product or category default would give, which the regime replaces.';
comment on column accounting.tax_regime_rule.target_id is 'Tax or account (by kind) used instead; NULL on a tax rule = the tax is dropped (no tax).';

create table accounting.payment_term (
  like core._base including all,
  name       text not null,
  company_id bigint references core.company default core.company_id(),
  note       text,
  early_discount_percent numeric,
  early_discount_days    int,
  active     boolean not null default true
);
comment on table accounting.payment_term is 'Conditions under which an invoice falls due, as one or more instalments.';
comment on column accounting.payment_term.company_id is 'Company whose payment term it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column accounting.payment_term.early_discount_percent is 'Early-payment discount: percentage taken off the invoice (base and tax alike) when it is paid in full within early_discount_days of the invoice date.';
comment on column accounting.payment_term.early_discount_days is 'Days after the invoice date during which the early-payment discount applies.';
comment on column accounting.payment_term.name is 'Name of the term as shown on documents (e.g. 30 days end of month).';
comment on column accounting.payment_term.note is 'Text explaining the term, printed on the invoice.';
comment on column accounting.payment_term.active is 'Whether the term can still be chosen on new documents; false archives it.';

create table accounting.payment_term_line (
  like core._base including all,
  term_id   bigint not null references accounting.payment_term on delete cascade,
  sequence  int not null default 10,
  value     text not null default 'percent' check (value in ('percent','fixed')),
  amount    numeric not null default 100,
  days      int not null default 0,
  end_of_month boolean not null default false
);
comment on table accounting.payment_term_line is 'One instalment: a percentage or fixed amount due N days after the invoice date (optionally end of month). The last line takes the remainder.';
comment on column accounting.payment_term_line.term_id is 'Payment term the instalment belongs to; removed with it.';
comment on column accounting.payment_term_line.sequence is 'Order of the instalments (lowest first); the last one takes whatever is left of the total.';
comment on column accounting.payment_term_line.value is 'How amount is read: percent (a percentage of the document total, tax included) or fixed (an amount in the document currency).';
comment on column accounting.payment_term_line.amount is 'Share of the instalment: a percentage of the total (default 100) or a fixed amount, by value. Ignored on the last line, which takes the remainder.';
comment on column accounting.payment_term_line.days is 'Days after the invoice date the instalment falls due (0 = on the invoice date).';
comment on column accounting.payment_term_line.end_of_month is 'Whether the due date is moved to the last day of the month reached after adding days.';

create table accounting.party_terms (
  like core._base including all,
  party_id bigint not null references core.party on delete cascade,
  company_id bigint not null default core.company_id() references core.company,
  receivable_account_id bigint references accounting.account,
  payable_account_id    bigint references accounting.account,
  customer_payment_term_id bigint references accounting.payment_term,
  supplier_payment_term_id bigint references accounting.payment_term,
  tax_regime_id bigint references accounting.tax_regime,
  price_list_id       bigint references catalog.price_list,
  supplier_currency_id bigint references core.currency,
  credit_limit numeric,
  invoice_send_method text check (invoice_send_method in ('email','post','peppol','edi','manual')),
  peppol_endpoint text,
  unique (party_id, company_id),
  withholding_tax_id bigint references accounting.tax
);
comment on column accounting.party_terms.withholding_tax_id is 'Tax withheld on this party''s bills (a purchase withholding tax) or invoices (a sale one, withheld by the customer): added to the default taxes of each product line (see accounting.tax.is_withholding).';
comment on table accounting.party_terms is 'Per-company commercial settings of a party: accounts, payment terms, tax regime, price list, credit limit.';
comment on column accounting.party_terms.party_id is 'Party (customer or vendor) the settings are for; one row per party and company.';
comment on column accounting.party_terms.company_id is 'Company the settings apply in (default: the request''s company).';
comment on column accounting.party_terms.receivable_account_id is 'Receivable account of this customer''s invoices and payments; NULL = the company setting receivable_account_id.';
comment on column accounting.party_terms.payable_account_id is 'Payable account of this vendor''s bills and payments; NULL = the company setting payable_account_id.';
comment on column accounting.party_terms.customer_payment_term_id is 'Payment term given by default to the party''s sales orders and customer invoices; NULL = none.';
comment on column accounting.party_terms.supplier_payment_term_id is 'Payment term given by default to the party''s purchase orders and vendor bills; NULL = none.';
comment on column accounting.party_terms.tax_regime_id is 'Tax regime of the party''s documents; NULL = detected from its country and VAT number when a document is created.';
comment on column accounting.party_terms.price_list_id is 'Price list applied to the party''s sales orders by default; it also sets their currency. NULL = the list price.';
comment on column accounting.party_terms.supplier_currency_id is 'Currency the vendor bills in: the default currency of purchase orders from this party; NULL = the company currency.';
comment on column accounting.party_terms.credit_limit is 'Most the customer may owe, in company currency: confirming a sales order that would take its open receivables above it is refused. NULL = no limit.';
comment on column accounting.party_terms.invoice_send_method is 'How the customer receives invoices: email, post (printed and mailed), peppol (e-invoice through the Peppol network), edi (another electronic connector), manual (handed over outside the system). NULL = not decided.';
comment on column accounting.party_terms.peppol_endpoint is 'Peppol electronic address of the party as "scheme:id" (e.g. 0208:0123456789); NULL = derived from its VAT number.';

create table accounting.category_account (
  like core._base including all,
  category_id bigint not null references catalog.category on delete cascade,
  company_id  bigint not null default core.company_id() references core.company,
  income_account_id  bigint references accounting.account,
  expense_account_id bigint references accounting.account,
  stock_valuation_account_id bigint references accounting.account,
  stock_variation_account_id bigint references accounting.account,
  price_difference_account_id bigint references accounting.account,
  unique (category_id, company_id),
  stock_input_account_id bigint references accounting.account
);
comment on table accounting.category_account is 'Default accounts of a product category in one company.';
comment on column accounting.category_account.stock_input_account_id is 'Goods received not invoiced (perpetual valuation): purchase receipts credit it and vendor bills debit it, at the order price. Empty: the company setting, else receipts are booked against the stock variation account.';
comment on column accounting.category_account.price_difference_account_id is 'Where a vendor bill''s difference with the order price goes when the goods are no longer in stock (perpetual valuation). Empty: the company setting, else the stock variation account.';
comment on column accounting.category_account.category_id is 'Product category the default accounts are for; a subcategory inherits from the nearest ancestor that has one set.';
comment on column accounting.category_account.company_id is 'Company the defaults apply in (default: the request''s company); each company has its own accounts.';
comment on column accounting.category_account.income_account_id is 'Account credited by the product lines of customer invoices for products of this category; NULL = the company setting income_account_id.';
comment on column accounting.category_account.expense_account_id is 'Account debited by the product lines of vendor bills for products of this category; NULL = the company setting expense_account_id.';
comment on column accounting.category_account.stock_valuation_account_id is 'Account holding the value of the stock on hand of this category (perpetual valuation); NULL = the company setting of the same name.';
comment on column accounting.category_account.stock_variation_account_id is 'Other side of deliveries, consumption, counts and scrap of this category (perpetual valuation); NULL = the company setting of the same name.';

create table accounting.product_tax (
  product_id bigint not null references catalog.product on delete cascade,
  tax_id     bigint not null references accounting.tax on delete cascade,
  primary key (product_id, tax_id)
);
comment on table accounting.product_tax is 'Default customer (usage sale) and vendor (usage purchase) taxes of a product.';
comment on column accounting.product_tax.product_id is 'Product the tax applies to by default; removed with it.';
comment on column accounting.product_tax.tax_id is 'Tax applied by default to the product''s lines: on customer invoices if its usage is sale, on vendor bills if purchase; removed with the tax.';

create table accounting.journal_entry (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  journal_id bigint not null references accounting.journal,
  type       text not null default 'entry' check (type in ('entry','customer_invoice','customer_credit_note','vendor_bill','vendor_credit_note','customer_receipt','vendor_receipt')),
  state      text not null default 'draft' check (state in ('draft','posted','cancelled')),
  name       text,
  ref        text,
  date       date not null default current_date,
  invoiced_on date,
  due_on date,
  delivered_on date,
  party_id bigint references core.party,
  shipping_party_id bigint references core.party,
  payment_term_id bigint references accounting.payment_term,
  tax_regime_id bigint references accounting.tax_regime,
  currency_id bigint not null references core.currency,
  currency_rate numeric not null default 1 check (currency_rate > 0),
  net_total numeric not null default 0,
  tax_total     numeric not null default 0,
  gross_total   numeric not null default 0,
  balance_due numeric not null default 0,
  early_discount_on date,
  early_discount_total numeric,
  payment_status text not null default 'not_paid' check (payment_status in ('not_paid','partial','paid','reversed')),
  payment_reference text,
  party_bank_account_id bigint references core.party_bank_account,
  owner_id   bigint references core.app_user,
  origin     text,
  terms_note  text,
  incoterm   text,
  reversed_entry_id bigint references accounting.journal_entry,
  posting_schedule  text not null default 'no' check (posting_schedule in ('no','at_date','monthly','quarterly','yearly')),
  sent_at    timestamptz,
  integrity_hash text,
  unique (company_id, journal_id, name),
  posted_at  timestamptz,
  reverse_on date,
  intercompany_entry_id bigint references accounting.journal_entry,
  approved_by bigint references core.app_user,
  approved_at timestamptz,
  approved_total numeric,
  integrity_seq bigint,
  previous_hash text,
  posted_by  bigint references core.app_user,
  posted_principal_id bigint references core.app_user,
  approved_fingerprint text,
  constraint journal_entry_reverse_on_check check (reverse_on is null or (type = 'entry' and reverse_on > date))
);
comment on column accounting.journal_entry.posted_at is '[action-only] When the entry was posted (validated): the ValidDate of the French audit file. Cleared when it is put back to draft.';
comment on column accounting.journal_entry.posted_by is '[action-only] User who posted the entry, a person or an agent (empty when a job posted it). Cleared when it is put back to draft.';
comment on column accounting.journal_entry.posted_principal_id is '[action-only] When an agent posted the entry, the person who answered for it at the time (core.app_user.principal_id). Cleared when it is put back to draft.';
comment on column accounting.journal_entry.posting_schedule is 'Post a draft automatically: at_date posts it on its date (the daily job accounting.posting_schedule); monthly, quarterly and yearly do the same and then repeat it, posting creates its recurring schedule (accounting.recurring_entry) with this entry as the model and first copy. no: posted by hand.';
comment on column accounting.journal_entry.reverse_on is 'Accrual: posting the entry also posts its reversal on this date (after the entry''s own date; manual entries only). [label: Reverse on]';
comment on column accounting.journal_entry.approved_by is '[action-only] Who approved the vendor bill for posting (accounting.journal_entry_approve), needed above the company''s bill_approval_threshold.';
comment on column accounting.journal_entry.approved_at is '[action-only] When the vendor bill was approved.';
comment on column accounting.journal_entry.integrity_hash is '[action-only] SHA-256 of the previous entry''s hash, the number, the date and every line (account:debit:credit), set when posted in a hash-chained journal.';
comment on column accounting.journal_entry.integrity_seq is '[action-only] Position of the entry in its journal''s hash chain (1 for the first), in posting order.';
comment on column accounting.journal_entry.previous_hash is '[action-only] Hash of the entry this one chains from (empty for the first of the chain).';
comment on column accounting.journal_entry.approved_total is '[action-only] The total the approval covers: a bill changed afterwards needs approving again.';
comment on column accounting.journal_entry.approved_fingerprint is '[action-only] What the approval covers (accounting.bill_fingerprint: party, currency, total and product lines): a bill changed afterwards needs approving again.';
comment on column accounting.journal_entry.intercompany_entry_id is 'The customer invoice or credit note of another company of the group this vendor bill or credit note mirrors (accounting.intercompany_mirror). [label: Intercompany invoice]';
comment on table accounting.journal_entry is 'Journal entry. type entry = free accounting entry; customer_invoice, customer_credit_note, customer_receipt = sales side (prefix customer_*); vendor_bill, vendor_credit_note, vendor_receipt = purchase side (prefix vendor_*). For invoices you write only the product lines: tax lines, the receivable/payable lines and all totals are derived. | flags: audited';
comment on column accounting.journal_entry.state is '[action-only] draft -> posted (accounting.journal_entry_post) -> cancelled or back to draft.';
comment on column accounting.journal_entry.name is '[action-only] Document number, assigned from the journal sequence when posted; an entry put back to draft keeps it.';
comment on column accounting.journal_entry.currency_rate is 'Units of document currency per 1 unit of company currency, frozen on the document.';
comment on column accounting.journal_entry.net_total is 'Total before tax in document currency (server computed).';
comment on column accounting.journal_entry.tax_total is 'Total tax in document currency (server computed).';
comment on column accounting.journal_entry.gross_total is 'Total including tax in document currency (server computed).';
comment on column accounting.journal_entry.balance_due is 'Amount still to be paid in document currency (server computed).';
comment on column accounting.journal_entry.payment_status is 'Server computed from reconciliations: not_paid, partial, paid, reversed.';
comment on column accounting.journal_entry.early_discount_on is 'Last day the early-payment discount of the payment term applies (server computed).';
comment on column accounting.journal_entry.early_discount_total is 'Amount in document currency that settles the invoice in full when paid on or before early_discount_on (server computed).';
comment on column accounting.journal_entry.owner_id is 'Salesperson / buyer responsible for the document.';
comment on column accounting.journal_entry.company_id is 'Company whose books the entry is in (default: the request''s company).';
comment on column accounting.journal_entry.journal_id is 'Journal the entry is recorded and numbered in; frozen once posted.';
comment on column accounting.journal_entry.type is 'What the entry is: entry (a free journal entry whose debits and credits are written by hand), customer_invoice, customer_credit_note and customer_receipt (sales side), vendor_bill, vendor_credit_note and vendor_receipt (purchase side). For the documents you write the product lines and the rest is derived; only an entry can carry reverse_on.';
comment on column accounting.journal_entry.ref is 'Free reference: on a vendor bill the vendor''s invoice number (the same number twice from one vendor blocks posting), elsewhere a memo or the source document. Can be changed after posting.';
comment on column accounting.journal_entry.date is 'Accounting date: the day the entry counts in the ledger and the period it belongs to (default: today, or the invoice date of an invoice). Must be after the lock date; frozen once posted.';
comment on column accounting.journal_entry.invoiced_on is 'Invoice date printed on the document; due dates and the exchange rate are computed from it. Set to the posting day if empty when posted. NULL on free entries.';
comment on column accounting.journal_entry.due_on is 'Date the whole document is due: the latest instalment of the payment term, kept current from the receivable or payable lines while the invoice is a draft. Free text on a free entry.';
comment on column accounting.journal_entry.delivered_on is 'Date the goods or services were delivered, stated on the invoice (the delivery date of the e-invoice). Can be changed after posting.';
comment on column accounting.journal_entry.party_id is 'Customer or vendor of the document; a free entry can leave it empty. Frozen once posted.';
comment on column accounting.journal_entry.shipping_party_id is 'Delivery address (a party) of a customer invoice when it differs from the invoiced party; its country decides the tax regime.';
comment on column accounting.journal_entry.payment_term_id is 'Payment term that splits the document into instalments and gives their due dates (default: the party''s customer or supplier term).';
comment on column accounting.journal_entry.tax_regime_id is 'Tax regime that maps the default taxes and accounts of the lines (default: the party''s regime, else detected from its country and VAT number).';
comment on column accounting.journal_entry.currency_id is 'Currency of the document and its totals (default: the company currency); its rate is frozen in currency_rate. Frozen once posted.';
comment on column accounting.journal_entry.payment_reference is 'Structured communication the customer quotes when paying (OGM, RF or the invoice number, per the company setting payment_reference_scheme); given to a customer invoice when posted if empty. Bank matching looks for it.';
comment on column accounting.journal_entry.party_bank_account_id is 'Bank account the document is to be paid to: the company''s account printed on a customer invoice or e-invoice (default: the main bank journal''s), the vendor''s on a bill. Can be changed after posting.';
comment on column accounting.journal_entry.origin is 'Source document the entry comes from (sales order, purchase order, payroll run, closing ...), by its number or name. Can be changed after posting.';
comment on column accounting.journal_entry.terms_note is 'Terms and conditions text printed at the bottom of the invoice (the note of the e-invoice).';
comment on column accounting.journal_entry.incoterm is 'Incoterm of the delivery (EXW, DAP ...) printed on the invoice; informational.';
comment on column accounting.journal_entry.reversed_entry_id is 'Entry this one reverses: the invoice a credit note cancels, the original of an automatic or exchange-difference reversal. Set when the reversal is created.';
comment on column accounting.journal_entry.sent_at is 'When the invoice was sent to the customer (by e-mail, post or e-invoicing); NULL = not sent yet. Can be set after posting.';
create index on accounting.journal_entry (company_id, type, state, date);
create index on accounting.journal_entry (party_id);

create table accounting.journal_line (
  like core._base including all,
  journal_entry_id    bigint not null references accounting.journal_entry on delete cascade,
  company_id bigint not null references core.company,
  date       date,
  sequence   int not null default 10,
  kind       text not null default 'entry' check (kind in ('entry','product','tax','payment_term','rounding','section','note')),
  account_id bigint references accounting.account,
  party_id bigint references core.party,
  name       text,
  debit      numeric not null default 0 check (debit >= 0),
  credit     numeric not null default 0 check (credit >= 0),
  balance    numeric generated always as (debit - credit) stored,
  currency_id bigint references core.currency,
  foreign_amount numeric not null default 0,
  variant_id bigint references catalog.variant,
  unit_id     bigint references core.unit,
  quantity   numeric not null default 1,
  unit_price numeric not null default 0,
  discount   numeric not null default 0 check (discount between 0 and 100),
  net_amount numeric not null default 0,
  gross_amount    numeric not null default 0,
  tax_ids    bigint[] not null default '{}',
  tax_id     bigint references accounting.tax,
  tax_base numeric,
  tax_tags   text[] not null default '{}',
  tax_distribution_id bigint references accounting.tax_distribution on delete set null,
  cash_basis_line_id bigint references accounting.journal_line on delete set null,
  analytic_distribution jsonb,
  due_on date,
  balance_due numeric not null default 0,
  foreign_balance_due numeric not null default 0,
  matching_ref text,
  check (debit = 0 or credit = 0),
  check (kind in ('section','note') or account_id is not null)
);
comment on table accounting.journal_line is 'Journal line: one debit or credit on an account. On invoices, kind product lines are entered by the user (variant, quantity, unit_price, discount, tax_ids); kinds tax and payment_term are generated.';
comment on column accounting.journal_line.balance is 'debit - credit in company currency.';
comment on column accounting.journal_line.foreign_amount is 'Signed amount in the line currency (positive = debit).';
comment on column accounting.journal_line.tax_ids is 'Taxes applied to this product line (accounting.tax ids).';
comment on column accounting.journal_line.tax_id is 'On a tax line: the tax that produced it.';
comment on column accounting.journal_line.tax_distribution_id is 'On a tax line: the distribution row (account, share, report tags) it was booked from (server set).';
comment on column accounting.journal_line.cash_basis_line_id is 'On a cash-basis tax entry: the invoice line whose tax or base amount this line releases (server set).';
comment on column accounting.journal_line.analytic_distribution is 'Share per analytic account: {"<analytic_account_id>": percent}.';
comment on column accounting.journal_line.balance_due is 'Unreconciled part of balance (server computed).';
comment on column accounting.journal_line.matching_ref is 'Shared code of a fully reconciled group of lines (server computed).';
comment on column accounting.journal_line.net_amount is 'Line amount before tax (server computed).';
comment on column accounting.journal_line.gross_amount is 'Line amount including tax (server computed).';
comment on column accounting.journal_line.journal_entry_id is 'Entry the line belongs to; a line stays on the entry it was created on.';
comment on column accounting.journal_line.company_id is 'Company of the entry; copied from it when the line is saved.';
comment on column accounting.journal_line.date is 'Accounting date of the line, copied from the entry when the line is saved and when it is posted; ledgers and balances filter on it.';
comment on column accounting.journal_line.sequence is 'Order of the lines on the document (lowest first); generated tax lines take 9000 and receivable or payable lines 9900 and up.';
comment on column accounting.journal_line.kind is 'Role of the line: entry (a debit or credit written by hand), product (an invoice line: variant, quantity, price, discount, taxes), tax (generated from the product lines'' taxes), payment_term (the generated receivable or payable instalment), rounding (cash rounding of the total), section and note (headings and text, no amounts).';
comment on column accounting.journal_line.account_id is 'General ledger account debited or credited; on a product line defaulted from the product category and the tax regime. Empty only on section and note lines.';
comment on column accounting.journal_line.party_id is 'Party the line concerns (default: the entry''s party); partner ledgers and matching group lines by it.';
comment on column accounting.journal_line.name is 'Label of the line (default: the product name on a product line, the tax name on a tax line). Can be changed after posting.';
comment on column accounting.journal_line.debit is 'Amount debited in company currency, 0 or more; a line is either a debit or a credit. On product lines computed from quantity, unit price, discount and the entry''s rate.';
comment on column accounting.journal_line.credit is 'Amount credited in company currency, 0 or more; a line is either a debit or a credit. On product lines computed from quantity, unit price, discount and the entry''s rate.';
comment on column accounting.journal_line.currency_id is 'Currency of foreign_amount: the document currency on invoice lines, else the company currency unless given.';
comment on column accounting.journal_line.variant_id is 'Product variant sold or bought on a product line; gives the default account, taxes and label.';
comment on column accounting.journal_line.unit_id is 'Unit the quantity is expressed in (default: the product''s unit).';
comment on column accounting.journal_line.quantity is 'Quantity of the product line in unit_id (default 1); the net amount is unit_price times quantity less the discount.';
comment on column accounting.journal_line.unit_price is 'Price per unit in the document currency before discount; tax excluded unless the tax is price-included.';
comment on column accounting.journal_line.discount is 'Discount on the product line in percent (0-100) of unit_price times quantity.';
comment on column accounting.journal_line.tax_base is 'On a tax line: the amount the tax was computed on, in the document currency.';
comment on column accounting.journal_line.tax_tags is 'VAT return grid tags the line feeds: the taxes'' base tags on a product line (invoice or refund tags by document type), the distribution''s tags on a tax line. Kept current by the database.';
comment on column accounting.journal_line.due_on is 'Due date of a receivable or payable instalment, from the payment term and the invoice date; ageing and matching order use it. Can be changed after posting.';
comment on column accounting.journal_line.foreign_balance_due is 'Unreconciled part of foreign_amount in the line currency; kept current by matching, 0 on accounts that are not reconcilable.';
create index on accounting.journal_line (journal_entry_id);
create index on accounting.journal_line (account_id, date);
create index on accounting.journal_line (party_id, account_id) where balance_due <> 0;

create table accounting.reconciliation (
  like core._base including all,
  company_id     bigint not null references core.company,
  debit_line_id  bigint not null references accounting.journal_line,
  credit_line_id bigint not null references accounting.journal_line,
  amount         numeric not null check (amount > 0),
  debit_amount_currency  numeric not null default 0,
  credit_amount_currency numeric not null default 0,
  exchange_difference numeric not null default 0,
  exchange_entry_id bigint references accounting.journal_entry,
  cash_basis_entry_id bigint references accounting.journal_entry,
  max_date       date
);
comment on table accounting.reconciliation is 'A (partial) match between a debit line and a credit line of the same account, e.g. invoice vs payment. Created by accounting.reconcile. When both lines are in the same foreign currency the match is made in that currency and exchange_difference (company currency; positive = loss on the debit line side) is booked by exchange_entry_id.';
create index on accounting.reconciliation (debit_line_id);
create index on accounting.reconciliation (credit_line_id);
comment on column accounting.reconciliation.cash_basis_entry_id is 'Entry that released the cash-basis taxes of the matched invoices in proportion to this match (reversed when the match is undone).';
comment on column accounting.reconciliation.company_id is 'Company of the two matched lines.';
comment on column accounting.reconciliation.debit_line_id is 'Line on the debit side of the match (the invoice line of a receivable, the payment of a payable).';
comment on column accounting.reconciliation.credit_line_id is 'Line on the credit side of the match (the payment of a receivable, the bill line of a payable).';
comment on column accounting.reconciliation.amount is 'Matched amount in company currency, positive; taken off the balance due of both lines.';
comment on column accounting.reconciliation.debit_amount_currency is 'Part of the debit line''s foreign_balance_due the match settles, in that line''s currency.';
comment on column accounting.reconciliation.credit_amount_currency is 'Part of the credit line''s foreign_balance_due the match settles, in that line''s currency, as a positive amount.';
comment on column accounting.reconciliation.exchange_difference is 'Realised exchange gain or loss in company currency when the two sides were booked at different rates; positive = a loss on the debit line side, 0 = none.';
comment on column accounting.reconciliation.exchange_entry_id is 'Entry that booked exchange_difference against the exchange gain or loss account; reversed when the match is undone.';
comment on column accounting.reconciliation.max_date is 'Date of the match: the later of the two lines'' dates, the settlement date used for the exchange entry and the partner ledger.';

create table accounting.payment_method (
  like core._base including all,
  journal_id bigint not null references accounting.journal on delete cascade,
  code       text not null default 'manual',
  name       text not null,
  direction  text not null check (direction in ('inbound','outbound')),
  outstanding_account_id bigint references accounting.account,
  sequence   int not null default 10
);
comment on table accounting.payment_method is 'A way of paying through a journal (manual, check, SEPA credit transfer, card terminal ...).';
comment on column accounting.payment_method.journal_id is 'Bank, cash or card journal the method pays through; removed with it.';
comment on column accounting.payment_method.code is 'Technical code of the method: manual (a transfer registered by hand), sepa_ct (SEPA credit transfer, gathered in payment batches), or a connector''s code.';
comment on column accounting.payment_method.name is 'Name shown when registering a payment (e.g. SEPA credit transfer).';
comment on column accounting.payment_method.direction is 'inbound = used for money received; outbound = used for money paid out.';
comment on column accounting.payment_method.outstanding_account_id is 'Account the payment is booked on instead of the journal''s bank account until the bank statement confirms it (outstanding receipts or payments); NULL = the bank account directly.';
comment on column accounting.payment_method.sequence is 'Order of a journal''s methods in lists (lowest first).';

create table accounting.payment (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text,
  direction  text not null check (direction in ('inbound','outbound')),
  counterparty_kind text not null default 'customer' check (counterparty_kind in ('customer','supplier')),
  party_id bigint references core.party,
  amount     numeric not null check (amount >= 0),
  currency_id bigint not null references core.currency,
  date       date not null default current_date,
  journal_id bigint not null references accounting.journal,
  payment_method_id bigint references accounting.payment_method,
  memo       text,
  state      text not null default 'draft' check (state in ('draft','posted','cancelled')),
  journal_entry_id    bigint references accounting.journal_entry,
  counterpart_account_id bigint references accounting.account,
  party_bank_account_id bigint references core.party_bank_account,
  check_number text,
  transaction_id bigint
);
comment on table accounting.payment is 'Money received from (inbound) or sent to (outbound) a party, with its own journal entry. Normally created by accounting.register_payment. | flags: audited';
comment on column accounting.payment.state is '[action-only] draft -> posted (accounting.payment_post) -> cancelled. Once posted, only the memo and the check number change.';
comment on column accounting.payment.company_id is 'Company receiving or paying the money (default: the request''s company).';
comment on column accounting.payment.name is 'Number of the payment: the number of its journal entry, set when posted.';
comment on column accounting.payment.direction is 'inbound = money received by the company; outbound = money paid out.';
comment on column accounting.payment.counterparty_kind is 'Whose balance the payment settles: customer (the receivable account) or supplier (the payable account). A refund to a customer is outbound with kind customer.';
comment on column accounting.payment.party_id is 'Customer or vendor the payment comes from or goes to.';
comment on column accounting.payment.amount is 'Amount paid in currency_id, 0 or more; direction gives the sign.';
comment on column accounting.payment.currency_id is 'Currency the payment is made in; converted to company currency at the rate of the payment date.';
comment on column accounting.payment.date is 'Date of the payment (default: today): the date of its journal entry and of the exchange rate.';
comment on column accounting.payment.journal_id is 'Bank, cash or credit-card journal the money goes through; its default account is the liquidity side unless the payment method has an outstanding account.';
comment on column accounting.payment.payment_method_id is 'How the payment is made within the journal (manual transfer, SEPA credit transfer ...); NULL = booked straight on the journal''s account.';
comment on column accounting.payment.memo is 'Free wording of the payment, the label of its journal entry (default: the numbers of the invoices it pays). Can be changed after posting.';
comment on column accounting.payment.journal_entry_id is 'Journal entry booked when the payment is posted: liquidity account against the party''s receivable or payable account.';
comment on column accounting.payment.counterpart_account_id is 'Receivable or payable account the payment is booked against; filled in when posted with the party''s or the company''s account by counterparty_kind unless given.';
comment on column accounting.payment.party_bank_account_id is 'Bank account of the party the money goes to; must belong to the party. SEPA credit transfers pay to it (default: the party''s confirmed active account).';
comment on column accounting.payment.check_number is 'Number of the cheque, for payments by cheque. Can be changed after posting.';
comment on column accounting.payment.transaction_id is 'Online payment transaction (card, wallet) that produced the payment; NULL for payments registered by hand.';

create table accounting.bank_statement_line (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  journal_id bigint not null references accounting.journal,
  statement_ref text,
  date       date not null,
  label      text not null,
  party_id bigint references core.party,
  company_name text,
  account_number text,
  amount     numeric not null,
  currency_id bigint references core.currency,
  foreign_amount numeric,
  foreign_currency_id bigint references core.currency,
  external_id text,
  details    jsonb not null default '{}',
  journal_entry_id    bigint references accounting.journal_entry,
  is_reconciled boolean not null default false,
  unique (journal_id, external_id)
);
comment on table accounting.bank_statement_line is 'One transaction of a bank or cash account as imported from the bank; matched to invoices/payments with accounting.statement_line_reconcile. statement_ref groups lines of one statement.';
comment on column accounting.bank_statement_line.is_reconciled is '[action-only] Set when the line has been matched.';
comment on column accounting.bank_statement_line.journal_entry_id is '[action-only] Entry the line is reconciled with (accounting.statement_line_reconcile, matching_rule_apply; cleared by bank_line_unreconcile).';
comment on column accounting.bank_statement_line.company_id is 'Company whose bank or cash account the line belongs to (default: the request''s company).';
comment on column accounting.bank_statement_line.journal_id is 'Bank or cash journal of the account the transaction was made on; its default account receives the money when the line is booked.';
comment on column accounting.bank_statement_line.statement_ref is 'Reference of the statement the line belongs to (the bank''s statement number); filled in from accounting.bank_statement when the line is attached to one.';
comment on column accounting.bank_statement_line.date is 'Booking date of the transaction at the bank; the date of the entry booked for it.';
comment on column accounting.bank_statement_line.label is 'Wording of the transaction as the bank gives it (communication, counterparty, description); the label of the entry booked for it and what matching rules read.';
comment on column accounting.bank_statement_line.party_id is 'Counterparty identified on the line (customer or vendor), from its bank account or the matching; NULL = not identified yet.';
comment on column accounting.bank_statement_line.amount is 'Signed amount in the account''s currency: positive = money received, negative = money paid out.';
comment on column accounting.bank_statement_line.currency_id is 'Currency of amount; NULL = the journal''s currency, else the company''s.';
comment on column accounting.bank_statement_line.foreign_amount is 'Original amount of a transaction made in another currency than the account''s, before the bank converted it; NULL = same currency as the account.';
comment on column accounting.bank_statement_line.foreign_currency_id is 'Currency of foreign_amount; NULL = the transaction was in the account''s currency.';
comment on column accounting.bank_statement_line.details is 'Other data the bank gave about the transaction, as JSON (transaction code, bank reference, end-to-end id, value date ...); {} = none.';

create table accounting.bank_statement_link (
  like core._base including all,
  company_id bigint not null references core.company,
  statement_line_id bigint not null references accounting.bank_statement_line on delete cascade,
  journal_entry_id bigint not null references accounting.journal_entry,
  unique (statement_line_id, journal_entry_id)
);
comment on table accounting.bank_statement_link is 'Every entry a reconciled bank statement line stands for: the payments it links (one bank debit can settle several) or the entry booked for it. An entry belongs to one statement line. Written by the reconciliation actions only.';
comment on column accounting.bank_statement_link.company_id is 'Company of the statement line and the entry.';
comment on column accounting.bank_statement_link.statement_line_id is 'Reconciled bank statement line.';
comment on column accounting.bank_statement_link.journal_entry_id is 'Entry the statement line stands for: a payment it settles, or the entry booked for it. An entry belongs to one statement line.';
create index on accounting.bank_statement_link (journal_entry_id);

create table accounting.matching_rule (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name      text not null,
  trigger   text not null default 'manual' check (trigger in ('manual','auto_suggest','auto_validate')),
  match     jsonb not null default '{}',
  lines     jsonb not null default '[]',
  sequence  int not null default 10,
  active    boolean not null default true
);
comment on table accounting.matching_rule is 'Bank reconciliation rule: match = conditions on statement lines (label contains, amount range, party, journal); lines = counterpart entries to propose [{account_id, percent|amount, tax_ids, label}].';
comment on column accounting.matching_rule.company_id is 'Company whose bank lines the rule applies to (default: the request''s company).';
comment on column accounting.matching_rule.name is 'Name of the rule (e.g. Bank charges); the label of the counterpart it proposes.';
comment on column accounting.matching_rule.trigger is 'How the rule acts on a statement line it matches: manual (offered as a suggestion when asked), auto_suggest (proposed with its counterpart lines, ranked higher), auto_validate (booked and reconciled without review; needs conditions and lines).';
comment on column accounting.matching_rule.sequence is 'Order in which the rules are tried on a statement line (lowest first).';
comment on column accounting.matching_rule.active is 'Whether the rule is still applied; false switches it off and keeps it.';

create table accounting.analytic_dimension (
  like core._base including all,
  name      text not null,
  parent_id bigint references accounting.analytic_dimension,
  applicability jsonb not null default '{}',
  color     smallint not null default 0
);
comment on table accounting.analytic_dimension is 'An analytic dimension (Projects, Departments ...). applicability says where a distribution on this plan is optional/mandatory/unavailable.';
comment on column accounting.analytic_dimension.name is 'Name of the dimension (plan), e.g. Projects, Departments.';
comment on column accounting.analytic_dimension.parent_id is 'Parent dimension when plans are nested; NULL = a top-level plan.';
comment on column accounting.analytic_dimension.applicability is 'JSON saying where a distribution on this plan is optional, mandatory or unavailable, per kind of document (e.g. {"invoice": "mandatory"}); {} = optional everywhere. Read by screens and agents, not enforced by the database.';
comment on column accounting.analytic_dimension.color is 'Colour index used to show the plan''s accounts and tags in the interface; 0 = none.';

create table accounting.analytic_account (
  like core._base including all,
  dimension_id bigint not null references accounting.analytic_dimension,
  name       text not null,
  code       text,
  party_id bigint references core.party,
  company_id bigint references core.company default core.company_id(),
  active     boolean not null default true
);
comment on table accounting.analytic_account is 'Cost/profit centre within a plan: a project, department, contract ...';
comment on column accounting.analytic_account.company_id is 'Company whose analytic account it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column accounting.analytic_account.dimension_id is 'Analytic dimension (plan) the account belongs to, e.g. Projects or Departments.';
comment on column accounting.analytic_account.name is 'Name of the cost or profit centre.';
comment on column accounting.analytic_account.code is 'Short reference of the analytic account for imports and reports; optional.';
comment on column accounting.analytic_account.party_id is 'Customer or partner the analytic account follows, when it tracks one client or contract.';
comment on column accounting.analytic_account.active is 'Whether the analytic account can still receive entries and distributions; false archives it and keeps its history.';

create table accounting.analytic_entry (
  like core._base including all,
  account_id bigint not null references accounting.analytic_account,
  company_id bigint not null default core.company_id() references core.company,
  date       date not null default current_date,
  name       text not null default '/',
  amount     numeric not null default 0,
  quantity   numeric not null default 0,
  unit_id     bigint references core.unit,
  party_id bigint references core.party,
  owner_id   bigint references core.app_user,
  variant_id bigint references catalog.variant,
  journal_line_id bigint references accounting.journal_line on delete cascade,
  category   text not null default 'other' check (category in ('other','invoice','vendor_bill','timesheet','manufacturing','expense','allocation'))
);
comment on table accounting.analytic_entry is 'Analytic entry: an amount (positive = revenue, negative = cost) and/or a quantity (hours for timesheets) on an analytic account. Generated from posted journal lines; timesheets are rows with category timesheet.';
comment on column accounting.analytic_entry.account_id is 'Analytic account the amount or quantity is booked on.';
comment on column accounting.analytic_entry.company_id is 'Company the entry belongs to (default: the request''s company).';
comment on column accounting.analytic_entry.date is 'Date of the entry: the journal entry''s date when generated from a posted line, the day the hours were worked for a timesheet.';
comment on column accounting.analytic_entry.name is 'Label of the entry: the journal line''s label (else the entry number) when generated, the description for a timesheet; ''/'' when none.';
comment on column accounting.analytic_entry.amount is 'Amount in company currency, positive = revenue, negative = cost: the line''s share of debit minus credit with the sign reversed when generated from a posted line, minus hours times hourly cost for a timesheet.';
comment on column accounting.analytic_entry.quantity is 'Quantity that goes with the amount: the share of the product line''s quantity when generated from it, hours for a timesheet; 0 when none.';
comment on column accounting.analytic_entry.unit_id is 'Unit of quantity: the product line''s unit, Hour for a timesheet; NULL = no unit.';
comment on column accounting.analytic_entry.party_id is 'Customer or vendor of the journal line or project the entry comes from.';
comment on column accounting.analytic_entry.owner_id is 'User the entry is attributed to: the employee''s user for a timesheet.';
comment on column accounting.analytic_entry.variant_id is 'Product variant of the journal line the entry comes from.';
comment on column accounting.analytic_entry.journal_line_id is 'Posted journal line the entry was generated from through its analytic distribution; removed with it when the entry goes back to draft. NULL for timesheets, allocations and manual entries.';
comment on column accounting.analytic_entry.category is 'Where the entry comes from: invoice (a customer invoice or credit note), vendor_bill (a bill or vendor credit note), timesheet (hours logged on a task), manufacturing (production costs), expense (employee expenses), allocation (a period-end allocation run), other (manual entries and free journal entries).';
create index on accounting.analytic_entry (account_id, date);

create table accounting.analytic_rule (
  like core._base including all,
  company_id bigint references core.company default core.company_id(),
  party_id bigint references core.party,
  product_id bigint references catalog.product,
  category_id bigint references catalog.category,
  account_code_prefix text,
  distribution jsonb not null
);
comment on table accounting.analytic_rule is 'Rule proposing an analytic distribution for lines matching party/product/category/account prefix.';
comment on column accounting.analytic_rule.company_id is 'Company whose analytic rule it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column accounting.analytic_rule.party_id is 'Party whose lines the rule applies to; NULL = any party.';
comment on column accounting.analytic_rule.product_id is 'Product whose lines the rule applies to; NULL = any product.';
comment on column accounting.analytic_rule.category_id is 'Product category whose lines the rule applies to; NULL = any category.';
comment on column accounting.analytic_rule.account_code_prefix is 'Leading digits of the general ledger accounts the rule applies to (e.g. 61 for every 61xxxx account); NULL = any account.';
comment on column accounting.analytic_rule.distribution is 'Analytic distribution the rule proposes, {"<analytic_account_id>": percent}, the percentages adding up to 100.';

create table accounting.report_line (
  like core._base including all,
  report    text not null,
  code      text not null,
  name      text not null,
  parent_code text,
  sequence  int not null default 10,
  account_types text[] not null default '{}',
  account_code_prefixes text[] not null default '{}',
  account_tags text[] not null default '{}',
  tax_tags  text[] not null default '{}',
  sign      smallint not null default 1 check (sign in (-1, 1)),
  country_id bigint references core.country,
  unique (report, code)
);
comment on table accounting.report_line is 'Line of a configurable financial statement (balance_sheet, profit_loss, tax_return ...): sums posted items whose account type / code prefix / account tag / tax tag matches. Evaluated by accounting.financial_report.';
comment on column accounting.report_line.report is 'Statement the line belongs to: balance_sheet_<pack> and profit_loss_<pack> for a localisation pack''s statutory layouts, tax_grids_<pack> for its VAT return grids, or a custom report name.';
comment on column accounting.report_line.code is 'Code of the line, unique within the report (a statutory line number or a VAT grid); parent_code points to it.';
comment on column accounting.report_line.name is 'Heading of the line as printed on the statement; translated per language.';
comment on column accounting.report_line.parent_code is 'Code of the line this one rolls up into; the parent totals its children. NULL = a top-level line.';
comment on column accounting.report_line.sequence is 'Order of the lines within the report (lowest first).';
comment on column accounting.report_line.account_types is 'Account types (accounting.account.type) whose balances the line sums; empty = not matched by type.';
comment on column accounting.report_line.account_code_prefixes is 'Leading digits of the account codes the line sums (e.g. 70 for every 70xxxx account); the longest prefix wins when several lines match. Empty = not matched by code.';
comment on column accounting.report_line.account_tags is 'Account tags (accounting.account.tags) the line sums; a tagged account goes to this line before any match by code or type. Empty = not matched by tag.';
comment on column accounting.report_line.tax_tags is 'VAT return grid tags (journal_line.tax_tags) whose amounts the line sums; empty = not a tax line.';
comment on column accounting.report_line.sign is '1 shows the balance as debit minus credit; -1 reverses it so that income, liabilities and equity read as positive amounts.';
comment on column accounting.report_line.country_id is 'Country whose statutory statement or VAT return the line belongs to; NULL = a report not tied to a country.';

create table accounting.edi_document (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  journal_entry_id    bigint references accounting.journal_entry on delete cascade,
  entity     text,
  entity_id  bigint,
  format     text not null,
  direction  text not null default 'outgoing' check (direction in ('outgoing','incoming')),
  state      text not null default 'to_send' check (state in ('to_send','sent','accepted','rejected','to_cancel','cancelled','error')),
  external_id text,
  attachment_id bigint references core.attachment,
  request    jsonb,
  response   jsonb,
  error      text,
  sent_at    timestamptz
);
comment on table accounting.edi_document is 'Electronic exchange of a document with a tax authority or network (Peppol, Factur-X, FatturaPA, ZATCA, SII, e-way bill ...). format names the connector; payloads are attachments.';
comment on column accounting.edi_document.company_id is 'Company sending or receiving the document (default: the request''s company).';
comment on column accounting.edi_document.journal_entry_id is 'Invoice or credit note the document carries; removed with it.';
comment on column accounting.edi_document.entity is 'Table of the record the document is about (accounting.journal_entry for an e-invoice), with entity_id.';
comment on column accounting.edi_document.entity_id is 'Id of the record named by entity.';
comment on column accounting.edi_document.format is 'Format and connector of the exchange: peppol_bis3 (UBL e-invoice), factur_x (CII XML), or another connector''s name.';
comment on column accounting.edi_document.direction is 'outgoing = a document the company sends (an invoice to a customer or an authority); incoming = one it receives.';
comment on column accounting.edi_document.state is 'Where the exchange stands: to_send waits for the connector; sent is handed over to the network; accepted and rejected are the receiver''s answer; to_cancel asks the connector to withdraw it; cancelled is withdrawn; error failed and can be queued again.';
comment on column accounting.edi_document.external_id is 'Identifier the network or authority gave the document once sent (message or submission id).';
comment on column accounting.edi_document.attachment_id is 'Attachment holding the generated payload (the XML file) of the document.';
comment on column accounting.edi_document.request is 'What was handed to the connector, as JSON: file name, receiver endpoint and SHA-256 of the payload.';
comment on column accounting.edi_document.response is 'Answer of the network or authority, as JSON, once received; NULL = none yet.';
comment on column accounting.edi_document.error is 'Why the exchange failed (state error); cleared when the document is queued again.';
comment on column accounting.edi_document.sent_at is 'When the connector handed the document over to the network; NULL = not sent yet.';

create table accounting.payment_provider (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  code       text not null,
  name       text not null,
  state      text not null default 'disabled' check (state in ('disabled','test','enabled')),
  journal_id bigint references accounting.journal,
  credentials jsonb not null default '{}',
  payment_methods text[] not null default '{}',
  supported_currency_ids bigint[] not null default '{}',
  supported_country_ids  bigint[] not null default '{}',
  captures_manually boolean not null default false,
  allows_saved_cards boolean not null default false,
  min_amount numeric, max_amount numeric,
  sequence   int not null default 10,
  unique (company_id, code)
);
comment on table accounting.payment_provider is 'Online payment service configuration (Stripe, Adyen, PayPal, Mollie, bank transfer ...).';
comment on column accounting.payment_provider.supported_country_ids is 'Countries where the provider is offered; empty = all. [references core.country]';
comment on column accounting.payment_provider.supported_currency_ids is 'Currencies the provider accepts; empty = all. [references core.currency]';
comment on column accounting.payment_provider.credentials is 'API keys and secrets; never returned by the API.';
comment on column accounting.payment_provider.company_id is 'Company whose provider account it is (default: the request''s company).';
comment on column accounting.payment_provider.code is 'Technical code of the provider (stripe, adyen, mollie, paypal, wire ...), unique per company; names the connector.';
comment on column accounting.payment_provider.name is 'Name shown to the shopper at checkout.';
comment on column accounting.payment_provider.state is 'disabled = not offered; test = offered against the provider''s test environment, no real money moves; enabled = live.';
comment on column accounting.payment_provider.journal_id is 'Bank journal that receives the money of confirmed transactions; a payment cannot be booked without it.';
comment on column accounting.payment_provider.payment_methods is 'Payment methods the provider offers (card, bancontact, ideal, transfer ...), as codes; empty = none advertised.';
comment on column accounting.payment_provider.captures_manually is 'Whether an authorised amount is captured by hand later (the transaction waits in authorized) instead of at once.';
comment on column accounting.payment_provider.allows_saved_cards is 'Whether shoppers may save a payment method at this provider for later charges (accounting.payment_token).';
comment on column accounting.payment_provider.min_amount is 'Smallest amount the provider is offered for at checkout; NULL = no minimum.';
comment on column accounting.payment_provider.max_amount is 'Largest amount the provider is offered for at checkout; NULL = no maximum.';
comment on column accounting.payment_provider.sequence is 'Order of the providers at checkout (lowest first).';

create table accounting.payment_token (
  like core._base including all,
  provider_id bigint not null references accounting.payment_provider on delete cascade,
  party_id  bigint not null references core.party on delete cascade,
  method      text,
  display     text,
  provider_ref text not null,
  active      boolean not null default true
);
comment on table accounting.payment_token is 'Saved payment method of a customer at a provider (tokenised card, mandate).';
comment on column accounting.payment_token.provider_id is 'Payment provider the method is saved at; removed with it.';
comment on column accounting.payment_token.party_id is 'Customer the saved method belongs to; removed with them.';
comment on column accounting.payment_token.method is 'Kind of payment method saved (card, sepa_debit ...), as the provider''s code.';
comment on column accounting.payment_token.display is 'What the customer sees to recognise it (e.g. Visa **** 4242).';
comment on column accounting.payment_token.provider_ref is 'Token or mandate reference the provider gave; charges are made with it, the card details stay at the provider.';
comment on column accounting.payment_token.active is 'Whether the saved method can still be charged; false when the customer removed it or it expired.';

create table accounting.payment_transaction (
  like core._base including all,
  company_id  bigint not null default core.company_id() references core.company,
  provider_id bigint not null references accounting.payment_provider,
  reference   text not null unique,
  provider_ref text,
  amount      numeric not null,
  currency_id bigint not null references core.currency,
  party_id  bigint references core.party,
  token_id    bigint references accounting.payment_token,
  operation   text not null default 'redirect' check (operation in ('redirect','direct','saved_card','offline','validation','refund')),
  state       text not null default 'draft' check (state in ('draft','pending','authorized','done','cancelled','error')),
  state_message text,
  entity      text,
  entity_id   bigint,
  payment_id  bigint references accounting.payment,
  source_transaction_id bigint references accounting.payment_transaction,
  provider_data jsonb not null default '{}'
);
comment on table accounting.payment_transaction is 'One online payment attempt for a document (entity = sales.sales_order or accounting.journal_entry). When done, accounting.transaction_done books the payment.';
comment on column accounting.payment_transaction.state is '[action-only] draft -> pending -> authorized -> done, or cancelled / error.';
comment on column accounting.payment_transaction.company_id is 'Company receiving the online payment (default: the request''s company).';
comment on column accounting.payment_transaction.provider_id is 'Payment provider the transaction goes through.';
comment on column accounting.payment_transaction.reference is 'Unique reference of the transaction given to the provider and shown to the shopper; the memo of the payment it books.';
comment on column accounting.payment_transaction.provider_ref is 'Identifier of the transaction at the provider (charge or payment intent id), set when it is confirmed.';
comment on column accounting.payment_transaction.amount is 'Amount of the transaction in currency_id; the amount of the payment booked when it is done.';
comment on column accounting.payment_transaction.currency_id is 'Currency the shopper pays in.';
comment on column accounting.payment_transaction.party_id is 'Customer paying; NULL for an anonymous shopper.';
comment on column accounting.payment_transaction.token_id is 'Saved payment method charged (operation saved_card); NULL otherwise.';
comment on column accounting.payment_transaction.operation is 'How the payment is taken: redirect (the shopper is sent to the provider''s page), direct (card details entered on the site), saved_card (a saved token is charged), offline (bank transfer or another payment outside the provider), validation (a check charge to save a card), refund (money returned on a source transaction).';
comment on column accounting.payment_transaction.state_message is 'Message from the provider explaining the state, mainly the reason of an error or a cancellation.';
comment on column accounting.payment_transaction.entity is 'Table of the document paid: sales.sales_order (a web order, confirmed when the transaction is done) or accounting.journal_entry (an invoice, reconciled when done).';
comment on column accounting.payment_transaction.entity_id is 'Id of the order or invoice named by entity.';
comment on column accounting.payment_transaction.payment_id is 'Payment booked when the transaction is done.';
comment on column accounting.payment_transaction.source_transaction_id is 'For a refund: the transaction whose money is returned.';
comment on column accounting.payment_transaction.provider_data is 'Data exchanged with the provider about the transaction (chosen method, session id, webhook payload), as JSON; {} = none.';
alter table accounting.payment add foreign key (transaction_id) references accounting.payment_transaction;

-- =====================================================================
-- Tax engine
-- =====================================================================
create function accounting.flatten_taxes(p_tax_ids bigint[])
returns table (id bigint, ord bigint, computation text, amount numeric, tax_included boolean, affects_later_taxes boolean, affected_by_earlier_taxes boolean)
language sql stable as $$
  select c.id,
         row_number() over (order by top.sequence, top.id, c.sequence, c.id),
         c.computation, c.amount, c.tax_included, c.affects_later_taxes, c.affected_by_earlier_taxes
    from accounting.tax top
    left join lateral unnest(case when top.computation = 'group' then top.child_tax_ids end) ch(id) on true
    join accounting.tax c on c.id = coalesce(ch.id, top.id)
   where top.id = any(coalesce(p_tax_ids, '{}')) and c.computation <> 'group'
$$;
comment on function accounting.flatten_taxes(bigint[]) is 'Expands group taxes into their children, in computation order.';

create function accounting.compute_taxes(
  p_tax_ids bigint[], p_unit_price numeric, p_quantity numeric default 1,
  p_currency_id bigint default null, p_is_refund boolean default false, p_round boolean default true)
returns jsonb language plpgsql stable as $$
declare
  v_dec int := coalesce((select decimals from core.currency where id = p_currency_id), 2);
  v_raw numeric := round(p_unit_price * p_quantity, v_dec);
  v_base numeric; v_extra numeric := 0; v_amount numeric; v_tax_base numeric; v_incl_sum numeric := 0;
  v_ea numeric := 0; v_ec numeric := 0; v_ia numeric := 0; v_ic numeric := 0; v_a numeric; v_c numeric; v_ba numeric; v_bc numeric;
  v_taxes jsonb := '[]'; t record; v_total numeric; v_adj_idx int; v_i int := 0;
begin
  -- Base B of a price that includes taxes, with cascades handled exactly. Walking the taxes in order,
  -- each amount is an affine function a*B + c of B: the tax base is B (+ the amounts of earlier taxes
  -- that affect later ones, when this tax is affected by them), so
  --   percent r:        a = r * base_a,           c = r * base_c
  --   gross_percent r:  a = r/(1-r) * base_a,     c = r/(1-r) * base_c
  --   fixed f:          a = 0,                    c = f * quantity
  -- The price is B plus the included taxes:  price = B + sum_incl(a*B + c)  =>  B = (price - sum_incl c) / (1 + sum_incl a).
  for t in select * from accounting.flatten_taxes(p_tax_ids) order by ord loop
    v_ba := 1 + case when t.affected_by_earlier_taxes then v_ea else 0 end;
    v_bc := case when t.affected_by_earlier_taxes then v_ec else 0 end;
    case t.computation
      when 'percent'       then v_a := v_ba * t.amount / 100.0; v_c := v_bc * t.amount / 100.0;
      when 'gross_percent' then v_a := v_ba * t.amount / (100.0 - t.amount); v_c := v_bc * t.amount / (100.0 - t.amount);
      else v_a := 0; v_c := t.amount * p_quantity;
    end case;
    if t.affects_later_taxes then v_ea := v_ea + v_a; v_ec := v_ec + v_c; end if;
    if t.tax_included then v_ia := v_ia + v_a; v_ic := v_ic + v_c; end if;
  end loop;
  v_base := round((v_raw - v_ic) / (1 + v_ia), v_dec);

  for t in select * from accounting.flatten_taxes(p_tax_ids) order by ord loop
    v_tax_base := v_base + case when t.affected_by_earlier_taxes then v_extra else 0 end;
    v_amount := case t.computation
                  when 'percent'  then v_tax_base * t.amount / 100.0
                  when 'fixed'    then t.amount * p_quantity
                  when 'gross_percent' then v_tax_base / (1 - t.amount / 100.0) - v_tax_base
                end;
    -- p_round false (company rounding "globally"): amounts stay exact and are rounded per tax over the document
    if p_round then v_amount := round(v_amount, v_dec); end if;
    if t.affects_later_taxes then v_extra := v_extra + v_amount; end if;
    if t.tax_included then
      v_incl_sum := v_incl_sum + v_amount;
      if t.computation <> 'fixed' then v_adj_idx := v_i; end if;
    end if;
    v_taxes := v_taxes || jsonb_build_object('tax_id', t.id, 'base', v_tax_base, 'amount', v_amount);
    v_i := v_i + 1;
  end loop;
  -- price-included taxes must add up exactly to (price - base): push the rounding cent on the last one
  if v_adj_idx is not null and v_incl_sum <> v_raw - v_base then
    v_taxes := jsonb_set(v_taxes, array[v_adj_idx::text, 'amount'],
                 to_jsonb((v_taxes -> v_adj_idx ->> 'amount')::numeric + (v_raw - v_base - v_incl_sum)));
  end if;
  select v_base + coalesce(sum((x ->> 'amount')::numeric), 0) into v_total from jsonb_array_elements(v_taxes) x;
  return jsonb_build_object('total_excluded', v_base, 'total_included', v_total, 'taxes', v_taxes);
end $$;
comment on function accounting.compute_taxes(bigint[], numeric, numeric, bigint, boolean, boolean) is '@action Compute taxes for a unit price and quantity. Returns {total_excluded, total_included, taxes:[{tax_id, base, amount}]}. Handles percent, fixed, gross_percent and group taxes, price-included taxes and taxes affecting the base of later ones (the base of an included price is solved exactly through the cascade). p_round false leaves tax amounts unrounded, for rounding per tax over a whole document. Read-only.';

create function accounting.map_taxes(p_tax_regime_id bigint, p_tax_ids bigint[]) returns bigint[] language sql stable as $$
  select coalesce(array_agg(distinct x) filter (where x is not null), '{}') from (
    select case when m.id is null then t else m.target_id end as x
      from unnest(p_tax_ids) t
      left join accounting.tax_regime_rule m
             on m.tax_regime_id = p_tax_regime_id and m.kind = 'tax' and m.source_id = t) s
$$;
comment on function accounting.map_taxes(bigint, bigint[]) is 'Applies a tax regime to a list of taxes.';

create function accounting.default_taxes(p_variant_id bigint, p_usage text, p_company_id bigint, p_tax_regime_id bigint default null)
returns bigint[] language sql stable as $$
  select accounting.map_taxes(p_tax_regime_id, coalesce(array_agg(t.id), '{}'))
    from catalog.variant v
    join accounting.product_tax pt on pt.product_id = v.product_id
    join accounting.tax t on t.id = pt.tax_id and t.usage = p_usage and t.company_id = p_company_id and t.active
   where v.id = p_variant_id
$$;
comment on function accounting.default_taxes(bigint, text, bigint, bigint) is 'Default sale or purchase taxes of a variant in a company after fiscal-position mapping.';

create function accounting.product_account(p_variant_id bigint, p_company_id bigint, p_kind text) returns bigint language sql stable as $$
  with recursive c as (
    select k.id, k.parent_id, 0 as depth from catalog.variant v join catalog.product p on p.id = v.product_id
      join catalog.category k on k.id = p.category_id where v.id = p_variant_id
    union all select k.id, k.parent_id, c.depth + 1 from catalog.category k join c on k.id = c.parent_id)
  select coalesce(
    (select case p_kind when 'income' then ca.income_account_id else ca.expense_account_id end
       from c join accounting.category_account ca on ca.category_id = c.id and ca.company_id = p_company_id
      where case p_kind when 'income' then ca.income_account_id else ca.expense_account_id end is not null
      order by c.depth limit 1),
    accounting.setting_id(p_company_id, p_kind || '_account_id'))
$$;
comment on function accounting.product_account(bigint, bigint, text) is 'Income or expense account for a variant: nearest category setting, else the company default.';

-- =====================================================================
-- Journal line maintenance
-- =====================================================================
create function accounting.journal_entry_sign(p_type text) returns int language sql immutable as
$$ select case when p_type in ('customer_invoice','vendor_credit_note','customer_receipt') then -1 else 1 end $$;

create function accounting.journal_line_before() returns trigger language plpgsql as $$
declare m accounting.journal_entry; v_sign int; v_tax jsonb; v_amt numeric; v_dec int;
begin
  if tg_op = 'DELETE' then
    select * into m from accounting.journal_entry where id = old.journal_entry_id;
    if found and m.state = 'posted' then perform core.fail('entry_posted', 'lines of a posted entry cannot be deleted', 'Reset the entry to draft or reverse it.'); end if;
    return old;
  end if;
  if tg_op = 'INSERT' and core.uid() is not null then new.created_by := core.uid(); end if;
  if tg_op = 'UPDATE' and not core.is_maintenance() then
    if new.journal_entry_id is distinct from old.journal_entry_id then
      perform core.fail('line_entry_fixed', 'a journal line stays on the entry it was created on', 'Delete the line and add it to the other entry.', 'journal_entry_id');
    end if;
    new.created_by := old.created_by;
  end if;
  select * into m from accounting.journal_entry where id = new.journal_entry_id;
  if m.state = 'posted' and tg_op = 'UPDATE' then
    -- outside an action only the label, the analytic split and the due date of a posted line change; a cash-basis line
    -- whose source line is deleted loses its link
    if (to_jsonb(new) - '{name,analytic_distribution,due_on,cash_basis_line_id,balance,extra,updated_at,updated_by}'::text[])
       is distinct from
       (to_jsonb(old) - '{name,analytic_distribution,due_on,cash_basis_line_id,balance,extra,updated_at,updated_by}'::text[])
       and not core.in_action() and not core.is_maintenance() then
      perform core.fail('entry_posted', 'a posted journal line cannot be modified', 'Reset the entry to draft or reverse it.');
    end if;
    return new;
  elsif m.state <> 'draft' and not core.in_action() then
    perform core.fail('entry_not_draft', 'lines can only be added to a draft entry');
  end if;
  new.company_id := m.company_id;
  new.date := m.date;
  new.party_id := coalesce(new.party_id, m.party_id);
  if m.type <> 'entry' and new.kind = 'product' and new.tax_ids is null then
    new.tax_ids := accounting.default_taxes(new.variant_id, case when m.type like 'customer_%' then 'sale' else 'purchase' end, m.company_id, m.tax_regime_id)
                   -- the party's withholding tax, on its side of the document
                   || coalesce((select array_agg(t.id) from accounting.party_terms pt join accounting.tax t on t.id = pt.withholding_tax_id and t.active
                                 where pt.party_id = core.account_holder(m.party_id) and pt.company_id = m.company_id
                                   and t.usage = case when m.type like 'customer_%' then 'sale' else 'purchase' end), '{}');
  end if;
  new.tax_ids := coalesce(new.tax_ids, '{}');
  if m.type <> 'entry' and new.kind = 'product' then
    v_sign := accounting.journal_entry_sign(m.type);
    select decimals into v_dec from core.currency c join core.company co on co.currency_id = c.id where co.id = m.company_id;
    if new.account_id is null then
      new.account_id := coalesce(
        accounting.product_account(new.variant_id, m.company_id, case when m.type like 'customer_%' then 'income' else 'expense' end),
        (select default_account_id from accounting.journal where id = m.journal_id));
      new.account_id := accounting.map_account(m.tax_regime_id, new.account_id);
    end if;
    -- tax-report tags of the base amount (cash-basis taxes report their base when paid, see accounting.cash_basis_entry)
    select coalesce(array_agg(distinct tag), '{}') into new.tax_tags
      from accounting.flatten_taxes(new.tax_ids) ft join accounting.tax t on t.id = ft.id and t.tax_point <> 'payment',
           unnest(case when m.type like '%credit_note' then t.base_tags_refund else t.base_tags_invoice end) tag;
    if new.name is null and new.variant_id is not null then
      select p.name into new.name from catalog.variant v join catalog.product p on p.id = v.product_id where v.id = new.variant_id;
    end if;
    v_tax := accounting.compute_taxes(new.tax_ids, new.unit_price * (1 - new.discount / 100.0), new.quantity, m.currency_id);
    new.net_amount := (v_tax ->> 'total_excluded')::numeric;
    new.gross_amount    := (v_tax ->> 'total_included')::numeric;
    new.currency_id := m.currency_id;
    new.foreign_amount := v_sign * new.net_amount;
    v_amt := round(new.foreign_amount / m.currency_rate, v_dec);
    new.debit := greatest(v_amt, 0); new.credit := greatest(-v_amt, 0);
  elsif new.kind in ('section','note') then
    new.debit := 0; new.credit := 0; new.foreign_amount := 0;
  elsif new.currency_id is null then
    select currency_id into new.currency_id from core.company where id = m.company_id;
    new.foreign_amount := new.debit - new.credit;
  end if;
  return new;
end $$;
create trigger journal_line_before before insert or update or delete on accounting.journal_line
  for each row execute function accounting.journal_line_before();

-- Early-payment discount (EU method: the discount reduces the taxable base, so the tax is reduced in the same proportion).
-- One row per amount the discount takes back, signed like the invoice line it comes from:
--   product: the base, per income/expense account (or the company's discount account) with the refund base tags;
--   tax:     the tax, per tax line, on the final tax account with the refund tags of its distribution.
-- A cash-basis tax line is reduced on its final account: its transition amount is released in full by the payment
-- and the discount together.
create function accounting.early_discount_lines(p_journal_entry_id bigint)
returns table (kind text, account_id bigint, tax_id bigint, tax_tags text[], amount numeric, balance numeric)
language sql stable as $$
  with m as (
    select e.*, pt.early_discount_percent / 100.0 as pct,
           (select decimals from core.currency where id = e.currency_id) as cdec,
           (select c.decimals from core.company co join core.currency c on c.id = co.currency_id where co.id = e.company_id) as dec,
           accounting.setting_id(e.company_id, case when e.type like 'customer_%' then 'early_payment_discount_loss_account_id'
                                                    else 'early_payment_discount_gain_account_id' end) as disc_account,
           (select min(l.account_id) from accounting.journal_line l where l.journal_entry_id = e.id and l.kind = 'product') as fallback_account
      from accounting.journal_entry e join accounting.payment_term pt on pt.id = e.payment_term_id
     where e.id = p_journal_entry_id and e.type in ('customer_invoice','vendor_bill') and pt.early_discount_percent > 0)
  select 'product', coalesce(m.disc_account, l.account_id), null::bigint, x.tags,
         round(sum(l.foreign_amount) * m.pct, m.cdec), round(sum(l.debit - l.credit) * m.pct, m.dec)
    from m join accounting.journal_line l on l.journal_entry_id = m.id and l.kind = 'product'
    cross join lateral (select coalesce(array_agg(distinct tag order by tag), '{}') as tags
                          from accounting.flatten_taxes(l.tax_ids) ft join accounting.tax t on t.id = ft.id, unnest(t.base_tags_refund) tag) x
   group by coalesce(m.disc_account, l.account_id), x.tags, m.pct, m.cdec, m.dec
  having round(sum(l.foreign_amount) * m.pct, m.cdec) <> 0
  union all
  select 'tax', case when t.tax_point = 'payment' then coalesce(d.account_id, m.fallback_account) else l.account_id end, l.tax_id,
         coalesce((select r.tags from accounting.tax_distribution r where r.tax_id = l.tax_id and r.document_type = 'refund'
                    and r.account_id is not distinct from d.account_id order by r.id limit 1),
                  case when t.tax_point = 'payment' then d.tags else l.tax_tags end, '{}'),
         round(l.foreign_amount * m.pct, m.cdec), round((l.debit - l.credit) * m.pct, m.dec)
    from m join accounting.journal_line l on l.journal_entry_id = m.id and l.kind = 'tax'
    join accounting.tax t on t.id = l.tax_id
    left join accounting.tax_distribution d on d.id = l.tax_distribution_id
   where round(l.foreign_amount * m.pct, m.cdec) <> 0
$$;
comment on function accounting.early_discount_lines(bigint) is 'Amounts an early-payment discount takes off an invoice or bill: base per account and tax per tax line, signed like the invoice lines. Empty when the payment term has no discount.';

create function accounting.journal_entry_sync(p_journal_entry_id bigint) returns void language plpgsql as $$
declare m accounting.journal_entry; v_sign int; v_dec int; v_acc bigint; v_total_cur numeric; v_total_bal numeric;
        v_rest_cur numeric; v_rest_bal numeric; pt record; v_n int; v_i int := 0; v_cur numeric; v_bal numeric; v_term bigint;
        v_round boolean; v_cdec int; v_disc numeric;
begin
  select * into m from accounting.journal_entry where id = p_journal_entry_id;
  if not found or m.state <> 'draft' or m.type = 'entry' then return; end if;
  v_sign := accounting.journal_entry_sign(m.type);
  select decimals into v_dec from core.currency c join core.company co on co.currency_id = c.id where co.id = m.company_id;
  select decimals into v_cdec from core.currency where id = m.currency_id;
  -- company setting: round each line's tax (per_line), or each tax once over the whole document (globally)
  select tax_calculation_rounding <> 'globally' into v_round from core.company where id = m.company_id;
  delete from accounting.journal_line where journal_entry_id = m.id and kind in ('tax','payment_term');
  if exists (select 1 from accounting.journal_line l, accounting.flatten_taxes(l.tax_ids) ft join accounting.tax t on t.id = ft.id
              where l.journal_entry_id = m.id and l.kind = 'product' and t.tax_point = 'payment' and t.transition_account_id is null) then
    perform core.fail('cash_basis_account_missing', 'a tax due on payment has no transition account',
                      'Set transition_account_id on every tax whose tax_point is payment.');
  end if;

  -- tax lines, grouped by tax and distribution; cash-basis taxes wait on their transition account, without report tags
  insert into accounting.journal_line (journal_entry_id, company_id, kind, name, account_id, tax_id, tax_base, tax_tags, tax_distribution_id,
                                    currency_id, foreign_amount, debit, credit, sequence)
  select m.id, m.company_id, 'tax', t.name,
         case when t.tax_point = 'payment' then t.transition_account_id else coalesce(d.account_id, x.fallback_account) end,
         x.tax_id, round(x.base, v_cdec), case when t.tax_point = 'payment' then '{}' else coalesce(d.tags, '{}') end, d.id,
         m.currency_id, v_sign * a.amt,
         greatest(round(v_sign * a.amt / m.currency_rate, v_dec), 0), greatest(-round(v_sign * a.amt / m.currency_rate, v_dec), 0), 9000
    from (select (e ->> 'tax_id')::bigint as tax_id, sum((e ->> 'base')::numeric) as base, sum((e ->> 'amount')::numeric) as amount,
                 min(l.account_id) as fallback_account
            from accounting.journal_line l,
                 jsonb_array_elements(accounting.compute_taxes(l.tax_ids, l.unit_price * (1 - l.discount / 100.0), l.quantity, m.currency_id, false, v_round) -> 'taxes') e
           where l.journal_entry_id = m.id and l.kind = 'product'
           group by 1) x
    join accounting.tax t on t.id = x.tax_id
    left join accounting.tax_distribution d on d.tax_id = x.tax_id
          and d.document_type = case when m.type like '%credit_note' then 'refund' else 'invoice' end
    cross join lateral (select round(x.amount * coalesce(d.factor_percent, 100) / 100.0, (select decimals from core.currency where id = m.currency_id)) as amt) a
   where a.amt <> 0;

  -- receivable / payable lines following the payment term
  select -coalesce(sum(foreign_amount), 0), -coalesce(sum(debit - credit), 0) into v_total_cur, v_total_bal
    from accounting.journal_line where journal_entry_id = m.id and kind in ('product','tax','rounding');
  select case when m.type like 'customer_%' then coalesce(pt2.receivable_account_id, accounting.setting_id(m.company_id, 'receivable_account_id'))
              else coalesce(pt2.payable_account_id, accounting.setting_id(m.company_id, 'payable_account_id')) end
    into v_acc
    from (select 1) one left join accounting.party_terms pt2
      on pt2.party_id = core.account_holder(m.party_id) and pt2.company_id = m.company_id;
  if v_acc is null then
    perform core.fail('missing_account', 'no receivable/payable account configured',
                      'Set company.settings.receivable_account_id and payable_account_id.');
  end if;
  v_term := m.payment_term_id;
  v_rest_cur := v_total_cur; v_rest_bal := v_total_bal;
  select count(*) into v_n from accounting.payment_term_line where term_id = v_term;
  if v_n = 0 then
    insert into accounting.journal_line (journal_entry_id, company_id, kind, name, account_id, currency_id, foreign_amount, debit, credit, due_on, sequence)
    values (m.id, m.company_id, 'payment_term', coalesce(m.payment_reference, m.ref, ''), v_acc, m.currency_id, v_total_cur,
            greatest(v_total_bal, 0), greatest(-v_total_bal, 0), coalesce(m.due_on, m.invoiced_on, m.date), 9900);
  else
    for pt in select * from accounting.payment_term_line where term_id = v_term order by sequence, id loop
      v_i := v_i + 1;
      if v_i = v_n then v_cur := v_rest_cur; v_bal := v_rest_bal;
      else
        v_cur := round(case pt.value when 'percent' then v_total_cur * pt.amount / 100.0 else sign(v_total_cur) * pt.amount end,
                       (select decimals from core.currency where id = m.currency_id));
        v_bal := round(v_cur / m.currency_rate, v_dec);
      end if;
      v_rest_cur := v_rest_cur - v_cur; v_rest_bal := v_rest_bal - v_bal;
      insert into accounting.journal_line (journal_entry_id, company_id, kind, name, account_id, currency_id, foreign_amount, debit, credit, due_on, sequence)
      values (m.id, m.company_id, 'payment_term', coalesce(m.payment_reference, m.ref, ''), v_acc, m.currency_id, v_cur,
              greatest(v_bal, 0), greatest(-v_bal, 0),
              case when pt.end_of_month
                   then (date_trunc('month', coalesce(m.invoiced_on, m.date) + pt.days) + interval '1 month - 1 day')::date
                   else coalesce(m.invoiced_on, m.date) + pt.days end, 9900 + v_i);
    end loop;
  end if;

  -- early-payment discount of the payment term: what settles the invoice if paid in time
  select sum(x.amount) into v_disc from accounting.early_discount_lines(m.id) x;
  update accounting.journal_entry set
    net_total = (select coalesce(sum(net_amount), 0) from accounting.journal_line where journal_entry_id = m.id and kind = 'product'),
    tax_total     = (select coalesce(sum(v_sign * foreign_amount), 0) from accounting.journal_line where journal_entry_id = m.id and kind = 'tax'),
    gross_total   = abs(v_total_cur),
    balance_due = abs(v_total_cur),
    due_on = (select max(due_on) from accounting.journal_line where journal_entry_id = m.id and kind = 'payment_term'),
    early_discount_on = case when v_disc is not null then coalesce(m.invoiced_on, m.date)
                               + coalesce((select early_discount_days from accounting.payment_term where id = m.payment_term_id), 0) end,
    early_discount_total = case when v_disc is not null then abs(v_total_cur) - abs(v_disc) end
  where id = m.id;
end $$;
comment on function accounting.journal_entry_sync(bigint) is 'Rebuilds the tax and receivable/payable lines and the totals of a draft invoice from its product lines. Called automatically.';

create function accounting.journal_line_after() returns trigger language plpgsql as $$
declare v_id bigint;
begin
  if pg_trigger_depth() > 1 then return null; end if;
  for v_id in select distinct c.journal_entry_id from changed c join accounting.journal_entry m on m.id = c.journal_entry_id
               where c.kind in ('product','rounding') and m.state = 'draft' and m.type <> 'entry' loop
    perform accounting.journal_entry_sync(v_id);
  end loop;
  return null;
end $$;
create trigger move_line_after_ins after insert on accounting.journal_line referencing new table as changed
  for each statement execute function accounting.journal_line_after();
create trigger move_line_after_upd after update on accounting.journal_line referencing new table as changed
  for each statement execute function accounting.journal_line_after();
create trigger move_line_after_del after delete on accounting.journal_line referencing old table as changed
  for each statement execute function accounting.journal_line_after();

create function accounting.journal_entry_before() returns trigger language plpgsql as $$
-- what a posted or cancelled entry still takes outside an action: descriptive fields that change no amount, account or date
declare v_free constant text[] := '{ref,terms_note,incoterm,owner_id,origin,sent_at,delivered_on,due_on,party_bank_account_id,extra,updated_at,updated_by,search_vector}';
begin
  if tg_op = 'DELETE' then
    if old.state = 'posted' or old.name is not null then
      perform core.fail('entry_numbered', 'an entry that has been posted cannot be deleted', 'Cancel or reverse it instead.');
    end if;
    return old;
  end if;
  if tg_op = 'INSERT' then
    -- the author is whoever creates the entry (the bill approval relies on it)
    if core.uid() is not null then new.created_by := core.uid(); end if;
    if new.currency_id is null then select currency_id into new.currency_id from core.company where id = new.company_id; end if;
    if new.type <> 'entry' and new.party_id is not null and new.payment_term_id is null then
      select case when new.type like 'customer_%' then customer_payment_term_id else supplier_payment_term_id end, coalesce(new.tax_regime_id, tax_regime_id)
        into new.payment_term_id, new.tax_regime_id
        from accounting.party_terms where party_id = core.account_holder(new.party_id) and company_id = new.company_id;
    end if;
    -- the accounting date of an invoice follows its invoice date unless given explicitly
    if new.type <> 'entry' and new.invoiced_on is not null and new.date = current_date then new.date := new.invoiced_on; end if;
    if new.type <> 'entry' and new.party_id is not null and new.tax_regime_id is null then
      new.tax_regime_id := accounting.detect_tax_regime(new.company_id, new.party_id, new.shipping_party_id);
    end if;
    new.currency_rate := core.rate(new.currency_id, new.company_id, coalesce(new.invoiced_on, new.date));
    return new;
  end if;
  if not core.is_maintenance() then
    new.created_by := old.created_by;
    if old.state <> 'draft' and not core.in_action() and (to_jsonb(new) - v_free) is distinct from (to_jsonb(old) - v_free) then
      perform core.fail('entry_posted', format('a %s entry only takes changes to its reference, notes and other descriptive fields', old.state),
                        'Reset it to draft or reverse it to change amounts, dates, party or totals.');
    end if;
  end if;
  if new.state = 'draft' and (new.currency_id, coalesce(new.invoiced_on, new.date)) is distinct from (old.currency_id, coalesce(old.invoiced_on, old.date)) then
    new.currency_rate := core.rate(new.currency_id, new.company_id, coalesce(new.invoiced_on, new.date));
  elsif old.state = 'posted' and new.state = 'posted'
        and (new.date, new.journal_id, new.party_id, new.currency_id, new.type, new.name, new.company_id)
            is distinct from (old.date, old.journal_id, old.party_id, old.currency_id, old.type, old.name, old.company_id) then
    perform core.fail('entry_posted', 'date, journal, party, currency and number of a posted entry are frozen');
  end if;
  return new;
end $$;
create trigger journal_entry_before before insert or update or delete on accounting.journal_entry
  for each row execute function accounting.journal_entry_before();

create function accounting.journal_entry_after_update() returns trigger language plpgsql as $$
begin
  if new.state = 'draft' and new.type <> 'entry' and pg_trigger_depth() = 1
     and (new.party_id, new.payment_term_id, new.currency_id, new.invoiced_on, new.date, new.currency_rate)
         is distinct from (old.party_id, old.payment_term_id, old.currency_id, old.invoiced_on, old.date, old.currency_rate) then
    update accounting.journal_line set updated_at = now() where journal_entry_id = new.id and kind = 'product';
    perform accounting.journal_entry_sync(new.id);
  end if;
  return null;
end $$;
create trigger journal_entry_after_update after update on accounting.journal_entry
  for each row execute function accounting.journal_entry_after_update();

-- balanced-entry guarantee, checked at commit for every posted entry touched: the entry a line was on and the one it is on
create function accounting.check_balanced() returns trigger language plpgsql as $$
declare v_entry bigint; v_diff numeric;
begin
  for v_entry in select distinct x from unnest(array[old.journal_entry_id, new.journal_entry_id]) x where x is not null loop
    select sum(l.debit - l.credit) into v_diff from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id
     where l.journal_entry_id = v_entry and m.state = 'posted';
    if coalesce(v_diff, 0) <> 0 then
      perform core.fail('entry_unbalanced', format('entry %s is not balanced (difference %s)', v_entry, v_diff));
    end if;
  end loop;
  return null;
end $$;
create constraint trigger journal_line_balanced after insert or update or delete on accounting.journal_line
  deferrable initially deferred for each row execute function accounting.check_balanced();

-- tables whose rows only actions write (matches, schedules, batch lines ...); a row removed or unlinked by a cascade
-- from its parent (a trigger-made write, pg_trigger_depth() > 1) follows it. tg_argv[0] is the hint.
create function accounting.written_by_actions() returns trigger language plpgsql as $$
begin
  if core.in_action() or core.is_maintenance() or (tg_op <> 'INSERT' and pg_trigger_depth() > 1) then
    return coalesce(new, old);
  end if;
  perform core.fail('written_by_actions', format('%s.%s is written by its actions only', tg_table_schema, tg_table_name), tg_argv[0]);
  return null;
end $$;
comment on function accounting.written_by_actions() is 'Trigger: refuses a direct insert, update or delete outside an action (a cascade from the parent row excepted).';
create trigger reconciliation_written_by_actions before insert or update or delete on accounting.reconciliation for each row
  execute function accounting.written_by_actions('Match lines with accounting.reconcile and undo a match with accounting.unreconcile.');
create trigger bank_statement_link_written_by_actions before insert or update or delete on accounting.bank_statement_link for each row
  execute function accounting.written_by_actions('Reconcile a statement line with accounting.statement_line_reconcile and undo it with bank_line_unreconcile.');

-- a tax distribution booked on a posted or cancelled entry stays: the tax report and the cash-basis entries read it
create function accounting.tax_distribution_before_delete() returns trigger language plpgsql as $$
begin
  if not core.is_maintenance() and exists (select 1 from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id
                                            where l.tax_distribution_id = old.id and m.state <> 'draft') then
    perform core.fail('tax_distribution_used', 'this tax distribution is booked on posted entries', 'Add a new distribution row and change the tax instead of deleting this one.');
  end if;
  return old;
end $$;
create trigger tax_distribution_before_delete before delete on accounting.tax_distribution for each row execute function accounting.tax_distribution_before_delete();

-- a payment that is no longer a draft keeps its accounting fields: only its memo and check number change outside an action;
-- its journal belongs to its company and the bank account it pays to belongs to its party
create function accounting.payment_before() returns trigger language plpgsql as $$
declare v_free constant text[] := '{memo,check_number,extra,updated_at,updated_by,search_vector}';
begin
  if tg_op = 'DELETE' then
    if old.state <> 'draft' and not core.in_action() and not core.is_maintenance() then
      perform core.fail('payment_not_draft', format('a %s payment cannot be deleted', old.state), 'Reverse its journal entry instead.');
    end if;
    return old;
  end if;
  if tg_op = 'UPDATE' and old.state <> 'draft' and not core.in_action() and not core.is_maintenance()
     and (to_jsonb(new) - v_free) is distinct from (to_jsonb(old) - v_free) then
    perform core.fail('payment_not_draft', format('a %s payment keeps its amount, party, accounts and dates', old.state),
                      'Only the memo and the check number change; reverse its journal entry to correct it.');
  end if;
  if tg_op = 'INSERT' or new.journal_id is distinct from old.journal_id or new.company_id is distinct from old.company_id then
    if not exists (select 1 from accounting.journal where id = new.journal_id and company_id = new.company_id) then
      perform core.fail('not_found', format('journal %s not found in the company of the payment', new.journal_id), null, 'journal_id');
    end if;
  end if;
  if new.party_bank_account_id is not null
     and (tg_op = 'INSERT' or new.party_bank_account_id is distinct from old.party_bank_account_id or new.party_id is distinct from old.party_id)
     and not exists (select 1 from core.party_bank_account ba where ba.id = new.party_bank_account_id
                       and core.account_holder(ba.party_id) = core.account_holder(new.party_id)) then
    perform core.fail('bank_account_party', 'the bank account belongs to another party', 'Use an account of the payee or of its company.', 'party_bank_account_id');
  end if;
  return new;
end $$;
create trigger payment_before before insert or update or delete on accounting.payment for each row execute function accounting.payment_before();

-- =====================================================================
-- Actions: posting, reversing, reconciling, paying
-- =====================================================================
create function accounting.lock_date(p_company_id bigint, p_journal_type text) returns date language sql stable as $$
  select greatest(c.books_locked_until, case when p_journal_type = 'sale' then c.sales_locked_until end,
                  case when p_journal_type = 'purchase' then c.purchases_locked_until end)
    from core.company c where c.id = p_company_id
$$;
comment on function accounting.lock_date(bigint, text) is 'Last locked day for entries of a journal type in a company (books, plus sales or purchases); null when nothing is locked.';

create function accounting.check_lock_date(p_company_id bigint, p_date date, p_journal_type text) returns void language plpgsql stable as $$
begin
  if p_date <= coalesce(accounting.lock_date(p_company_id, p_journal_type), '-infinity') then
    perform core.fail('period_locked', format('the accounting period containing %s is locked', p_date),
                      'Use a later accounting date or ask an accountant to change the lock date.');
  end if;
end $$;

create function accounting.bill_fingerprint(p_journal_entry_id bigint) returns text language sql stable as $$
  select md5(concat_ws('|', m.party_id, m.currency_id, round(m.gross_total, 6),
             (select string_agg(concat_ws(':', l.account_id, l.variant_id, l.unit_id, round(l.quantity, 6), round(l.unit_price, 6), round(l.discount, 6), l.tax_ids::text),
                                ';' order by l.id)
                from accounting.journal_line l where l.journal_entry_id = m.id and l.kind = 'product')))
    from accounting.journal_entry m where m.id = p_journal_entry_id
$$;
comment on function accounting.bill_fingerprint(bigint) is 'Fingerprint of what a bill approval covers: party, currency, total and every product line (account, product, unit, quantity, price, discount, taxes).';

-- Vendor bill controls (company settings): approval above bill_approval_threshold, a supplier invoice number used twice,
-- and the three-way match of bill lines with their purchase order (bill_price_tolerance_percent, bill_quantity_tolerance_percent)
create function accounting.bill_control_blockers(p_journal_entry_ids bigint[])
returns table (journal_entry_id bigint, rank int, code text, message text, hint text, field text) language plpgsql stable as $$
begin
  return query
  select m.id, 7, 'approval_required',
         format('a bill of %s needs approval (threshold %s)', round(m.gross_total / m.currency_rate, 2), accounting.setting_text(m.company_id, 'bill_approval_threshold')),
         case when m.approved_at is null then 'Ask an approver to approve it (accounting.journal_entry_approve).'
              else 'The bill changed since it was approved: approve it again.' end, 'approved_by'
    from accounting.journal_entry m
   where m.id = any(p_journal_entry_ids) and m.state = 'draft' and m.type in ('vendor_bill', 'vendor_receipt')
     and accounting.setting_text(m.company_id, 'bill_approval_threshold') is not null
     and m.gross_total / m.currency_rate >= accounting.setting_text(m.company_id, 'bill_approval_threshold')::numeric
     and (m.approved_total is distinct from m.gross_total or m.approved_fingerprint is distinct from accounting.bill_fingerprint(m.id));
  return query
  select m.id, 8, 'duplicate_bill', format('%s already has invoice %s from this vendor', d.name, m.ref),
         'Check it is not the same invoice; if the vendor really reused the number, add a suffix to the reference.', 'ref'
    from accounting.journal_entry m
    join lateral (select x.id, coalesce(x.name, 'a draft bill') as name from accounting.journal_entry x
                   where x.company_id = m.company_id and x.type = m.type and x.id <> m.id and x.state <> 'cancelled'
                     and core.account_holder(x.party_id) = core.account_holder(m.party_id)
                     and upper(regexp_replace(x.ref, '[^A-Za-z0-9]', '', 'g')) = upper(regexp_replace(m.ref, '[^A-Za-z0-9]', '', 'g'))
                   order by x.id limit 1) d on true
   where m.id = any(p_journal_entry_ids) and m.state = 'draft' and m.type in ('vendor_bill', 'vendor_credit_note')
     and regexp_replace(coalesce(m.ref, ''), '[^A-Za-z0-9]', '', 'g') <> '';
  return query
  select m.id, 9, 'over_billed',
         format('%s: %s billed on the order, %s %s', coalesce(l.name, p.name), pl.billed_qty,
                case when coalesce(p.billing_basis, 'receipt') = 'purchase' then 'ordered' else 'received' end,
                case when coalesce(p.billing_basis, 'receipt') = 'purchase' then pl.quantity else pl.received_qty end),
         'Bill what was received (or ordered), or raise the tolerance bill_quantity_tolerance_percent.', 'lines'
    from accounting.journal_entry m
    join accounting.journal_line l on l.journal_entry_id = m.id and l.kind = 'product' and l.purchase_order_line_id is not null
    join purchasing.purchase_order_line pl on pl.id = l.purchase_order_line_id
    join catalog.variant v on v.id = pl.variant_id join catalog.product p on p.id = v.product_id
   where m.id = any(p_journal_entry_ids) and m.state = 'draft' and m.type = 'vendor_bill'
     and accounting.setting_text(m.company_id, 'bill_quantity_tolerance_percent') is not null
     and pl.billed_qty > (case when coalesce(p.billing_basis, 'receipt') = 'purchase' then pl.quantity else pl.received_qty end)
                         * (1 + accounting.setting_text(m.company_id, 'bill_quantity_tolerance_percent')::numeric / 100.0);
  return query
  select m.id, 10, 'price_above_order',
         format('%s: billed at %s, ordered at %s', coalesce(l.name, p.name), round(l.unit_price * (1 - l.discount / 100.0), 4),
                round(pl.unit_price * (1 - pl.discount / 100.0) * core.unit_convert(1, l.unit_id, pl.unit_id), 4)),
         'Check the price with the vendor, or raise the tolerance bill_price_tolerance_percent.', 'lines'
    from accounting.journal_entry m
    join accounting.journal_line l on l.journal_entry_id = m.id and l.kind = 'product' and l.purchase_order_line_id is not null
    join purchasing.purchase_order_line pl on pl.id = l.purchase_order_line_id
    join purchasing.purchase_order o on o.id = pl.order_id and o.currency_id = m.currency_id
    join catalog.variant v on v.id = pl.variant_id join catalog.product p on p.id = v.product_id
   where m.id = any(p_journal_entry_ids) and m.state = 'draft' and m.type = 'vendor_bill'
     and accounting.setting_text(m.company_id, 'bill_price_tolerance_percent') is not null
     and l.unit_price * (1 - l.discount / 100.0)
         > pl.unit_price * (1 - pl.discount / 100.0) * core.unit_convert(1, l.unit_id, pl.unit_id)
           * (1 + accounting.setting_text(m.company_id, 'bill_price_tolerance_percent')::numeric / 100.0);
end $$;
comment on function accounting.bill_control_blockers(bigint[]) is 'The vendor bill controls of accounting.journal_entry_blockers: approval above the company''s bill_approval_threshold (in company currency, gross), an invoice number (ref, ignoring spaces and punctuation) the vendor already used on another bill, and, when the tolerances are set, bill lines billing more than was received (or ordered) or above the order price.';

create function accounting.journal_entry_blockers(p_journal_entry_ids bigint[])
returns table (journal_entry_id bigint, code text, message text, hint text, field text) language sql stable as $$
  -- what stops each draft entry from being posted, in the order accounting.journal_entry_post checks it
  select x.id, x.code, x.message, x.hint, x.field from (
    select m.id, 1 as rank, 'party_required' as code, 'an invoice needs a party' as message,
           case when m.type like 'customer_%' then 'Choose the customer.' else 'Choose the vendor.' end as hint, 'party_id' as field
      from accounting.journal_entry m where m.id = any(p_journal_entry_ids) and m.state = 'draft' and m.type <> 'entry' and m.party_id is null
    union all
    select m.id, 2, 'negative_total', 'an invoice total cannot be negative', 'Create a credit note instead.', 'gross_total'
      from accounting.journal_entry m where m.id = any(p_journal_entry_ids) and m.state = 'draft' and m.type <> 'entry' and m.gross_total < 0
    union all
    select m.id, 3, 'move_empty', case when m.type = 'entry' then 'the entry has no lines' else 'the invoice has no product line' end,
           'Add at least one line.', 'lines'
      from accounting.journal_entry m where m.id = any(p_journal_entry_ids) and m.state = 'draft'
       and not exists (select 1 from accounting.journal_line l where l.journal_entry_id = m.id
                          and case when m.type = 'entry' then l.kind not in ('section','note') else l.kind = 'product' end)
    union all
    select m.id, 4, 'period_locked', format('the accounting period containing %s is locked', m.date),
           format('Use a date after %s, or ask an accountant to change the lock date.', accounting.lock_date(m.company_id, j.type)), 'date'
      from accounting.journal_entry m join accounting.journal j on j.id = m.journal_id
     where m.id = any(p_journal_entry_ids) and m.state = 'draft' and m.date <= coalesce(accounting.lock_date(m.company_id, j.type), '-infinity')
    union all
    select m.id, 5, 'entry_unbalanced', format('debits and credits differ by %s', sum(l.debit - l.credit)), 'Add or correct a line so the entry balances.', 'lines'
      from accounting.journal_entry m join accounting.journal_line l on l.journal_entry_id = m.id
     where m.id = any(p_journal_entry_ids) and m.state = 'draft' and m.type = 'entry' group by m.id having sum(l.debit - l.credit) <> 0
    union all
    select m.id, 6, 'account_inactive', format('the entry uses the archived account %s %s', min(a.code), min(a.name)),
           'Choose an active account on that line, or reactivate the account.', 'lines'
      from accounting.journal_entry m join accounting.journal_line l on l.journal_entry_id = m.id join accounting.account a on a.id = l.account_id and not a.active
     where m.id = any(p_journal_entry_ids) and m.state = 'draft' group by m.id
    union all
    select b.journal_entry_id, b.rank, b.code, b.message, b.hint, b.field from accounting.bill_control_blockers(p_journal_entry_ids) b
  ) x order by x.id, x.rank
$$;
comment on function accounting.journal_entry_blockers(bigint[]) is '@action Why draft entries, invoices or bills cannot be posted yet, each with the field to fix and how: no party, a negative total, no line (no product line on an invoice), a locked period, unbalanced lines, an archived account, and the vendor bill controls (approval, a duplicate invoice number, the three-way match with the purchase order). The same checks, in the same order, as accounting_journal_entry_post. One row per problem; none means the entry can be posted. Read-only.';

create function accounting.integrity_hash(p_journal_entry_id bigint, p_previous text, p_name text, p_date date) returns text language sql stable as $$
  select encode(digest(coalesce(p_previous, '') || p_name || p_date::text ||
         (select string_agg(account_id::text || ':' || debit::text || ':' || credit::text, '|' order by id) from accounting.journal_line where journal_entry_id = p_journal_entry_id),
         'sha256'), 'hex')
$$;
comment on function accounting.integrity_hash(bigint, text, text, date) is 'Hash of a journal entry in its journal''s chain: SHA-256 of the previous entry''s hash, the number, the date and every line (account:debit:credit, in line order).';

create function accounting.journal_entry_post(p_journal_entry_id bigint) returns text language plpgsql set app.action = 'on' as $$
declare m accounting.journal_entry; j accounting.journal; v_diff numeric; v_prev text; v_hash text; v_seq bigint; v_name text; b record;
begin
  perform core.require_row('accounting.journal_entry', p_journal_entry_id, 'write');
  select * into m from accounting.journal_entry where id = p_journal_entry_id for update;
  if not found then perform core.fail('not_found', format('journal entry %s not found', p_journal_entry_id)); end if;
  if m.state <> 'draft' then perform core.fail('entry_not_draft', format('entry is %s, only draft entries can be posted', m.state)); end if;
  select * into j from accounting.journal where id = m.journal_id;
  -- the checks are accounting.journal_entry_blockers, so a screen can list every problem before anyone posts
  select * into b from accounting.journal_entry_blockers(array[m.id]) x where x.code = 'party_required';
  if found then perform core.fail(b.code, b.message, b.hint, b.field); end if;
  if m.type <> 'entry' then
    if m.invoiced_on is null then
      update accounting.journal_entry set invoiced_on = current_date where id = m.id;
    end if;
    perform accounting.journal_entry_sync(m.id);
    select * into m from accounting.journal_entry where id = p_journal_entry_id;
  end if;
  select * into b from accounting.journal_entry_blockers(array[m.id]) x limit 1;
  if found then perform core.fail(b.code, b.message, b.hint, b.field); end if;
  select sum(debit - credit) into v_diff from accounting.journal_line where journal_entry_id = m.id;
  if v_diff <> 0 then perform core.fail('entry_unbalanced', format('debits and credits differ by %s', v_diff)); end if;   -- an invoice whose lines do not balance after syncing

  v_name := coalesce(m.name, core.next_number('accounting.' || j.code || case when m.type like '%credit_note' then '.refund' else '' end, m.company_id, m.date,
                 case when m.type like '%credit_note' then 'R' else '' end || j.code || '/{year}/', 'yearly'));
  if j.hash_chain then
    -- the journal row holds the end of its chain: locking it makes every posting in the journal (invoices and credit
    -- notes alike) wait its turn, and each entry chains from the one posted before it, whatever their ids
    select last_integrity_hash, integrity_seq + 1 into v_prev, v_seq from accounting.journal where id = j.id for no key update;
    v_hash := accounting.integrity_hash(m.id, v_prev, v_name, m.date);
    update accounting.journal set last_integrity_hash = v_hash, integrity_seq = v_seq where id = j.id;
  end if;
  update accounting.journal_entry set state = 'posted', name = v_name, posted_at = now(), posted_by = core.uid(), posted_principal_id = core.principal_id(),
         integrity_hash = v_hash, previous_hash = v_prev, integrity_seq = v_seq
   where id = m.id;
  update accounting.journal_line l set
         date = m.date,
         balance_due = case when a.is_reconcilable or a.type in ('receivable','payable') then l.debit - l.credit else 0 end,
         foreign_balance_due = case when a.is_reconcilable or a.type in ('receivable','payable') then l.foreign_amount else 0 end
    from accounting.account a where a.id = l.account_id and l.journal_entry_id = m.id;
  -- analytic entries from distributions
  insert into accounting.analytic_entry (account_id, company_id, date, name, amount, quantity, unit_id, party_id, variant_id, journal_line_id, category)
  select d.key::bigint, m.company_id, m.date, coalesce(l.name, v_name), round(-(l.debit - l.credit) * d.value::numeric / 100.0, 2),
         l.quantity * d.value::numeric / 100.0, l.unit_id, l.party_id, l.variant_id, l.id,
         case when m.type like 'customer_%' then 'invoice' when m.type like 'vendor_%' then 'vendor_bill' else 'other' end
    from accounting.journal_line l, jsonb_each_text(l.analytic_distribution) d
   where l.journal_entry_id = m.id and l.analytic_distribution is not null;
  perform core.emit('accounting.journal_entry.posted', 'accounting.journal_entry', m.id, jsonb_build_object('name', v_name, 'type', m.type, 'gross_total', m.gross_total), m.company_id);
  -- an accrual reverses itself on the day given (once: a reposted entry keeps the reversal it has)
  if m.reverse_on is not null and not exists (select 1 from accounting.journal_entry where reversed_entry_id = m.id and state <> 'cancelled') then
    perform core.trust_begin(); perform accounting.journal_entry_reverse(m.id, m.reverse_on, 'automatic reversal', true); perform core.trust_end();
  end if;
  -- a monthly, quarterly or yearly entry repeats: it is the first copy of its recurring schedule (sql/22_assets_deferrals_budgets.sql)
  if m.posting_schedule in ('monthly', 'quarterly', 'yearly') and not exists (select 1 from accounting.recurring_entry where template_entry_id = m.id) then
    insert into accounting.recurring_entry (company_id, name, template_entry_id, frequency, start_date, occurrences, last_entry_id)
    values (m.company_id, coalesce(nullif(m.ref, ''), v_name), m.id, m.posting_schedule, m.date, 1, m.id);
  end if;
  return v_name;
end $$;
comment on function accounting.journal_entry_post(bigint) is '@action Validate and post a draft journal entry, invoice or bill: checks balance and lock dates, assigns the document number, freezes the lines; an entry with reverse_on also gets its reversal posted on that date, and a monthly, quarterly or yearly posting_schedule creates its recurring schedule. Returns the number. [when state in (draft)]';

create function accounting.integrity_check(p_journal_id bigint)
returns table (journal_entry_id bigint, integrity_seq bigint, name text, problem text, detail text) language sql stable as $$
  -- walks a hash-chained journal in chain order: every entry must chain from the one before it and still hash to what it was posted with
  with e as (
    select m.id, m.integrity_seq as seq, m.name, m.date, m.integrity_hash, m.previous_hash,
           lag(m.integrity_hash) over w as prior_hash, lag(m.integrity_seq) over w as prior_seq
      from accounting.journal_entry m
     where m.journal_id = p_journal_id and m.integrity_hash is not null
    window w as (order by m.integrity_seq nulls last, m.id))
  select x.* from (
    select e.id, e.seq, e.name, 'not_in_chain', 'the entry is hashed but has no position in the chain' from e where e.seq is null
    union all
    select e.id, e.seq, e.name, 'position_gap', format('position %s follows position %s', e.seq, coalesce(e.prior_seq, 0))
      from e where e.seq is not null and e.seq <> coalesce(e.prior_seq, 0) + 1
    union all
    select e.id, e.seq, e.name, 'broken_link', 'the entry does not chain from the entry before it'
      from e where e.seq is not null and e.previous_hash is distinct from e.prior_hash
    union all
    select e.id, e.seq, e.name, 'hash_mismatch', 'the number, date or lines changed after the entry was hashed'
      from e where e.integrity_hash is distinct from accounting.integrity_hash(e.id, e.previous_hash, e.name, e.date)
    union all
    select null::bigint, j.integrity_seq, j.name, 'chain_end', format('the journal''s chain ends at position %s, its last entry is at %s', j.integrity_seq, coalesce(t.seq, 0))
      from accounting.journal j left join lateral (select e.seq, e.integrity_hash from e where e.seq is not null order by e.seq desc limit 1) t on true
     where j.id = p_journal_id and (j.integrity_seq <> coalesce(t.seq, 0) or j.last_integrity_hash is distinct from t.integrity_hash)
  ) x(journal_entry_id, integrity_seq, name, problem, detail)
  order by x.integrity_seq nulls first, x.journal_entry_id
$$;
comment on function accounting.integrity_check(bigint) is '@action Verify the hash chain of a journal: one row per problem (an entry out of the chain, a gap, an entry not chained from the one before it, an entry whose number, date or lines changed after it was hashed, a journal whose chain end does not match its last entry). None means the chain is intact. Read-only.';

create function accounting.journal_entry_reset_to_draft(p_journal_entry_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare m accounting.journal_entry;
begin
  perform core.require_row('accounting.journal_entry', p_journal_entry_id, 'write');
  select * into m from accounting.journal_entry where id = p_journal_entry_id for update;
  if m.state not in ('posted','cancelled') then perform core.fail('entry_not_posted', 'only posted or cancelled entries can be reset to draft'); end if;
  if m.integrity_hash is not null then perform core.fail('entry_hashed', 'entries of a hash-chained journal can only be reversed'); end if;
  perform accounting.check_lock_date(m.company_id, m.date, (select type from accounting.journal where id = m.journal_id));
  if exists (select 1 from accounting.reconciliation r join accounting.journal_line l on l.id in (r.debit_line_id, r.credit_line_id) where l.journal_entry_id = m.id) then
    perform core.fail('entry_reconciled', 'the entry is reconciled', 'Call accounting.unreconcile on its lines first.');
  end if;
  if m.reverse_on is not null and exists (select 1 from accounting.journal_entry where reversed_entry_id = m.id and state = 'posted') then
    perform core.fail('reversal_posted', 'the entry''s automatic reversal is posted',
                      format('Reset and cancel its reversal %s first, or reverse the entry instead.',
                             (select name from accounting.journal_entry where reversed_entry_id = m.id and state = 'posted' limit 1)));
  end if;
  delete from accounting.analytic_entry where journal_line_id in (select id from accounting.journal_line where journal_entry_id = m.id);
  update accounting.journal_entry set state = 'draft', posted_at = null, posted_by = null, posted_principal_id = null where id = m.id;
  update accounting.journal_line set balance_due = 0, foreign_balance_due = 0 where journal_entry_id = m.id;
end $$;
comment on function accounting.journal_entry_reset_to_draft(bigint) is '@action Put a posted or cancelled entry back to draft so it can be corrected. Refused when reconciled, locked or hash-chained. [when state in (posted, cancelled); payment_status in (not_paid)]';

create function accounting.journal_entry_cancel(p_journal_entry_id bigint) returns void language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('accounting.journal_entry', p_journal_entry_id, 'write');
  update accounting.journal_entry set state = 'cancelled' where id = p_journal_entry_id and state = 'draft';
  if not found then perform core.fail('entry_not_draft', 'only draft entries can be cancelled', 'Reset to draft first, or reverse a posted entry.'); end if;
end $$;
comment on function accounting.journal_entry_cancel(bigint) is '@action Cancel a draft entry (it keeps its number if it had one). [when state in (draft)]';

create function accounting.journal_entry_approve(p_journal_entry_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare m accounting.journal_entry; v_kind text;
begin
  perform core.require_row('accounting.journal_entry', p_journal_entry_id, 'write');
  perform core.require('accounting', 'admin');
  select * into m from accounting.journal_entry where id = p_journal_entry_id for update;
  if m.state <> 'draft' or m.type not in ('vendor_bill', 'vendor_receipt') then
    perform core.fail('not_approvable', 'only draft vendor bills are approved');
  end if;
  -- segregation of duties: a person approves, and not a bill they or one of their agents entered (the system user excepted)
  select kind into v_kind from core.app_user where id = core.uid();
  if v_kind = 'agent' then
    perform core.fail('approver_agent', 'an agent cannot approve a bill', 'A member of staff with accounting admin rights approves it.');
  end if;
  if core.uid() is not null and v_kind is distinct from 'system'
     and (exists (select 1 from core.app_user a
                   where a.id in (select m.created_by union select l.created_by from accounting.journal_line l where l.journal_entry_id = m.id and l.kind = 'product')
                     and (a.id = core.uid() or (a.kind = 'agent' and a.principal_id = core.uid())))
          or exists (select 1 from core.audit_log g where g.entity = 'accounting.journal_entry' and g.entity_id = m.id and g.operation = 'insert'
                       and g.principal_id = core.uid())) then
    perform core.fail('approver_is_author', 'you or your agent entered this bill, so someone else approves it', 'Ask another approver.');
  end if;
  update accounting.journal_entry set approved_by = core.uid(), approved_at = now(), approved_total = m.gross_total,
         approved_fingerprint = accounting.bill_fingerprint(m.id) where id = m.id;
  perform core.emit('accounting.journal_entry.approved', 'accounting.journal_entry', m.id, jsonb_build_object('name', m.ref, 'gross_total', m.gross_total), m.company_id);
end $$;
comment on function accounting.journal_entry_approve(bigint) is '@action Approve a draft vendor bill for posting (needed above the company''s bill_approval_threshold). A person with accounting admin rights who did not enter the bill or its lines, directly or through one of their agents; agents do not approve. The approval covers the party, currency, total and product lines: a bill changed in any of them needs approving again. [when state in (draft)]';

create function accounting.refresh_payment_state(p_journal_entry_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare v_res numeric; m accounting.journal_entry;
begin
  select * into m from accounting.journal_entry where id = p_journal_entry_id;
  if m.type = 'entry' then return; end if;
  select core.round_cur(coalesce(sum(abs(foreign_balance_due)), 0), m.currency_id) into v_res from accounting.journal_line where journal_entry_id = p_journal_entry_id and kind = 'payment_term';
  update accounting.journal_entry set balance_due = v_res,
         payment_status = case when v_res = 0 and exists (select 1 from accounting.journal_entry r where r.reversed_entry_id = p_journal_entry_id and r.state = 'posted') then 'reversed'
                              when v_res = 0 then 'paid' when v_res < gross_total then 'partial' else 'not_paid' end
   where id = p_journal_entry_id;
  if v_res = 0 then perform core.emit('accounting.journal_entry.paid', 'accounting.journal_entry', p_journal_entry_id, '{}', m.company_id); end if;
end $$;

create function accounting.exchange_entry(p_company_id bigint, p_date date, p_account_id bigint, p_party_id bigint, p_amount numeric,
                                          p_currency_id bigint, p_label text) returns bigint language plpgsql set app.action = 'on' as $$
declare v_journal bigint := coalesce(accounting.setting_id(p_company_id, 'exchange_journal_id'), accounting.setting_id(p_company_id, 'misc_journal_id'));
        v_pl bigint := accounting.setting_id(p_company_id, case when p_amount > 0 then 'exchange_loss_account_id' else 'exchange_gain_account_id' end);
        v_entry bigint; v_line bigint;
begin
  -- p_amount > 0: the account must be credited (loss); < 0: debited (gain)
  if v_journal is null or v_pl is null then
    perform core.fail('missing_account', 'an exchange difference must be booked but the exchange journal or gain/loss accounts are not configured',
                      'Set company.settings.exchange_journal_id, exchange_gain_account_id and exchange_loss_account_id (a localisation pack does this).');
  end if;
  insert into accounting.journal_entry (company_id, journal_id, type, date, party_id, currency_id, ref)
  values (p_company_id, v_journal, 'entry', p_date, p_party_id, (select currency_id from core.company where id = p_company_id), p_label)
  returning id into v_entry;
  insert into accounting.journal_line (journal_entry_id, company_id, account_id, party_id, name, debit, credit, currency_id, foreign_amount)
  values (v_entry, p_company_id, p_account_id, p_party_id, p_label, greatest(-p_amount, 0), greatest(p_amount, 0), p_currency_id, 0)
  returning id into v_line;
  insert into accounting.journal_line (journal_entry_id, company_id, account_id, party_id, name, debit, credit, currency_id, foreign_amount)
  values (v_entry, p_company_id, v_pl, p_party_id, p_label, greatest(p_amount, 0), greatest(-p_amount, 0), p_currency_id, 0);
  perform core.trust_begin(); perform accounting.journal_entry_post(v_entry); perform core.trust_end();
  -- the adjustment line is consumed by the reconciliation it belongs to
  update accounting.journal_line set balance_due = 0, foreign_balance_due = 0 where id = v_line;
  return v_entry;
end $$;
comment on function accounting.exchange_entry(bigint, date, bigint, bigint, numeric, bigint, text) is 'Posts an exchange gain/loss entry adjusting an account by an amount in company currency (positive = loss). Used by reconciliation and revaluation.';

-- Cash-basis taxes: an invoice books them on the tax's transition account without report tags; each match of the
-- invoice (with a payment, a credit note, a discount) releases the matched share: transition -> final tax account
-- with the distribution's tags, and the base re-booked on its own account with the base tags (a pair of lines that
-- nets to zero), so tax reports count the tax when it is paid. The last match releases exactly what is left.
create function accounting.cash_basis_entry(p_reconciliation_id bigint) returns bigint language plpgsql set app.action = 'on' as $$
declare r accounting.reconciliation; s record; l record; v_entry bigint; v_journal bigint; v_dec int; v_p numeric; v_full boolean;
        v_moved numeric; v_target numeric;
begin
  select * into r from accounting.reconciliation where id = p_reconciliation_id;
  select cu.decimals into v_dec from core.company co join core.currency cu on cu.id = co.currency_id where co.id = r.company_id;
  for s in
    select m.id, m.name, m.type, m.party_id, m.gross_total, abs(x.matched) as matched
      from (values (r.debit_line_id, r.debit_amount_currency), (r.credit_line_id, r.credit_amount_currency)) x(line_id, matched)
      join accounting.journal_line jl on jl.id = x.line_id
      join accounting.journal_entry m on m.id = jl.journal_entry_id
     where m.type <> 'entry' and m.gross_total <> 0
       and exists (select 1 from accounting.journal_line il, accounting.flatten_taxes(il.tax_ids) ft join accounting.tax t on t.id = ft.id
                    where il.journal_entry_id = m.id and il.kind = 'product' and t.tax_point = 'payment')
  loop
    v_p := least(s.matched / s.gross_total, 1);
    v_full := not exists (select 1 from accounting.journal_line where journal_entry_id = s.id and kind = 'payment_term'
                                                                    and (balance_due <> 0 or foreign_balance_due <> 0));
    for l in
      select il.id, il.account_id, il.debit - il.credit as bal, il.name, null::bigint as tax_id, il.account_id as final_account, x.tags
        from accounting.journal_line il
        cross join lateral (select coalesce(array_agg(distinct tag order by tag), '{}') as tags
                              from accounting.flatten_taxes(il.tax_ids) ft join accounting.tax t on t.id = ft.id and t.tax_point = 'payment',
                                   unnest(case when s.type like '%credit_note' then t.base_tags_refund else t.base_tags_invoice end) tag) x
       where il.journal_entry_id = s.id and il.kind = 'product' and cardinality(x.tags) > 0
      union all
      select il.id, il.account_id, il.debit - il.credit, il.name, il.tax_id,
             coalesce(d.account_id, (select min(p.account_id) from accounting.journal_line p where p.journal_entry_id = s.id and p.kind = 'product')),
             coalesce(d.tags, '{}')
        from accounting.journal_line il join accounting.tax t on t.id = il.tax_id and t.tax_point = 'payment'
        left join accounting.tax_distribution d on d.id = il.tax_distribution_id
       where il.journal_entry_id = s.id and il.kind = 'tax'
    loop
      select coalesce(sum(cl.debit - cl.credit), 0) into v_moved
        from accounting.journal_line cl join accounting.journal_entry ce on ce.id = cl.journal_entry_id and ce.state = 'posted'
       where cl.cash_basis_line_id = l.id;
      v_target := case when v_full then l.bal - v_moved else round(l.bal * v_p, v_dec) end;
      continue when v_target = 0;
      if v_entry is null then
        v_journal := coalesce(accounting.setting_id(r.company_id, 'tax_cash_basis_journal_id'), accounting.setting_id(r.company_id, 'misc_journal_id'));
        if v_journal is null then
          perform core.fail('missing_account', 'a cash-basis tax entry must be booked but no journal is configured',
                            'Set company.settings.tax_cash_basis_journal_id or misc_journal_id.');
        end if;
        insert into accounting.journal_entry (company_id, journal_id, type, date, party_id, currency_id, ref)
        values (r.company_id, v_journal, 'entry', r.max_date, s.party_id, (select currency_id from core.company where id = r.company_id),
                'Cash basis of ' || coalesce(s.name, ''))
        returning id into v_entry;
      end if;
      insert into accounting.journal_line (journal_entry_id, company_id, account_id, party_id, name, debit, credit, tax_id, tax_tags, cash_basis_line_id)
      values (v_entry, r.company_id, l.final_account, s.party_id, l.name, greatest(v_target, 0), greatest(-v_target, 0), l.tax_id, l.tags, l.id),
             (v_entry, r.company_id, l.account_id, s.party_id, l.name, greatest(-v_target, 0), greatest(v_target, 0), null, '{}', null);
    end loop;
  end loop;
  if v_entry is null then return null; end if;
  perform core.trust_begin(); perform accounting.journal_entry_post(v_entry); perform core.trust_end();
  update accounting.journal_line set balance_due = 0, foreign_balance_due = 0 where journal_entry_id = v_entry;
  update accounting.reconciliation set cash_basis_entry_id = v_entry where id = r.id;
  perform core.emit('accounting.journal_entry.cash_basis_released', 'accounting.journal_entry', v_entry,
                    jsonb_build_object('reconciliation_id', r.id), r.company_id);
  return v_entry;
end $$;
comment on function accounting.cash_basis_entry(bigint) is 'Posts the cash-basis tax entry of one reconciliation: releases the matched share of the invoices'' payment-point taxes from the transition account to the final tax account, with report tags on tax and base. Called by accounting.reconcile. Returns the entry id, or null when nothing is due on payment.';

create function accounting.reconcile(p_line_ids bigint[]) returns text language plpgsql set app.action = 'on' as $$
declare d record; c record; v_amt numeric; v_dc numeric; v_cc numeric; v_ref text; v_company bigint; v_cnt int; v_entry bigint;
        v_ccy bigint; v_dec int; v_cur numeric; v_dbal numeric; v_cbal numeric; v_diff numeric; v_exchange_entry bigint; v_cdec int;
        v_on date; v_dval numeric; v_cval numeric; v_rec bigint;
begin
  perform core.require('accounting', 'write');
  perform core.require_row('accounting.journal_line', x, 'write') from unnest(p_line_ids) x;
  select count(distinct l.account_id), min(l.company_id) into v_cnt, v_company
    from accounting.journal_line l where l.id = any(p_line_ids);
  if v_cnt is distinct from 1 then perform core.fail('reconcile_accounts', 'lines to reconcile must all be on the same account'); end if;
  if exists (select 1 from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id
              join accounting.account a on a.id = l.account_id
             where l.id = any(p_line_ids) and (m.state <> 'posted' or not (a.is_reconcilable or a.type in ('receivable','payable')))) then
    perform core.fail('reconcile_invalid', 'only posted lines on a reconcilable account can be reconciled');
  end if;
  select co.currency_id, cu.decimals into v_ccy, v_dec from core.company co join core.currency cu on cu.id = co.currency_id where co.id = v_company;
  loop
    select * into d from accounting.journal_line where id = any(p_line_ids) and balance_due > 0
     order by coalesce(due_on, date), id limit 1 for update;
    exit when not found;
    select * into c from accounting.journal_line where id = any(p_line_ids) and balance_due < 0
     order by (currency_id = d.currency_id) desc, coalesce(due_on, date), id limit 1 for update;
    exit when not found;
    v_diff := 0; v_exchange_entry := null;
    if d.currency_id = c.currency_id and d.currency_id <> v_ccy and d.foreign_balance_due > 0 and c.foreign_balance_due < 0 then
      -- same foreign currency: match in that currency; each side leaves at its own booked rate, the gap is an exchange difference
      select decimals into v_cdec from core.currency where id = d.currency_id;
      v_cur := least(d.foreign_balance_due, -c.foreign_balance_due);
      v_dbal := case when v_cur = d.foreign_balance_due then d.balance_due else round(d.balance_due * v_cur / d.foreign_balance_due, v_dec) end;
      v_cbal := case when v_cur = -c.foreign_balance_due then -c.balance_due else round(-c.balance_due * v_cur / -c.foreign_balance_due, v_dec) end;
      v_amt := least(v_dbal, v_cbal); v_dc := v_cur; v_cc := v_cur;
      v_diff := v_dbal - v_cbal;
      if v_diff <> 0 then
        v_exchange_entry := accounting.exchange_entry(v_company, greatest(d.date, c.date), d.account_id, coalesce(d.party_id, c.party_id), v_diff, d.currency_id,
                                             'Exchange difference');
      end if;
      update accounting.journal_line set balance_due = balance_due - v_dbal, foreign_balance_due = foreign_balance_due - v_cur where id = d.id;
      update accounting.journal_line set balance_due = balance_due + v_cbal, foreign_balance_due = foreign_balance_due + v_cur where id = c.id;
    elsif d.currency_id <> c.currency_id and (d.currency_id <> v_ccy or c.currency_id <> v_ccy) and d.foreign_balance_due > 0 and c.foreign_balance_due < 0 then
      -- different currencies (e.g. a USD invoice paid from a GBP account): value both open amounts in company currency
      -- at the settlement date (the later of the two dates) to know how much of each side the match settles; each side
      -- then leaves at its own booked rate and the gap is the realised exchange difference
      v_on := greatest(d.date, c.date);
      v_dval := case when d.currency_id = v_ccy then d.foreign_balance_due else d.foreign_balance_due / core.rate(d.currency_id, v_company, v_on) end;
      v_cval := case when c.currency_id = v_ccy then -c.foreign_balance_due else -c.foreign_balance_due / core.rate(c.currency_id, v_company, v_on) end;
      v_dc := round(d.foreign_balance_due * least(v_cval / v_dval, 1), (select decimals from core.currency where id = d.currency_id));
      v_cc := round(-c.foreign_balance_due * least(v_dval / v_cval, 1), (select decimals from core.currency where id = c.currency_id));
      v_dbal := case when v_dc = d.foreign_balance_due then d.balance_due else round(d.balance_due * v_dc / d.foreign_balance_due, v_dec) end;
      v_cbal := case when v_cc = -c.foreign_balance_due then -c.balance_due else round(-c.balance_due * v_cc / -c.foreign_balance_due, v_dec) end;
      v_amt := least(v_dbal, v_cbal);
      v_diff := v_dbal - v_cbal;
      if v_diff <> 0 then
        v_exchange_entry := accounting.exchange_entry(v_company, v_on, d.account_id, coalesce(d.party_id, c.party_id), v_diff, d.currency_id,
                                             'Exchange difference');
      end if;
      update accounting.journal_line set balance_due = balance_due - v_dbal, foreign_balance_due = foreign_balance_due - v_dc where id = d.id;
      update accounting.journal_line set balance_due = balance_due + v_cbal, foreign_balance_due = foreign_balance_due + v_cc where id = c.id;
    else
      v_amt := least(d.balance_due, -c.balance_due);
      v_dc := case when v_amt = d.balance_due then d.foreign_balance_due
                   else round(d.foreign_balance_due * v_amt / d.balance_due, (select decimals from core.currency where id = d.currency_id)) end;
      v_cc := case when v_amt = -c.balance_due then -c.foreign_balance_due
                   else round(-c.foreign_balance_due * v_amt / -c.balance_due, (select decimals from core.currency where id = c.currency_id)) end;
      update accounting.journal_line set balance_due = balance_due - v_amt, foreign_balance_due = foreign_balance_due - v_dc where id = d.id;
      update accounting.journal_line set balance_due = balance_due + v_amt, foreign_balance_due = foreign_balance_due + v_cc where id = c.id;
    end if;
    insert into accounting.reconciliation (company_id, debit_line_id, credit_line_id, amount, debit_amount_currency, credit_amount_currency,
                                           exchange_difference, exchange_entry_id, max_date)
    values (v_company, d.id, c.id, v_amt, v_dc, v_cc, v_diff, v_exchange_entry, greatest(d.date, c.date)) returning id into v_rec;
    perform accounting.cash_basis_entry(v_rec);
  end loop;
  if not exists (select 1 from accounting.journal_line where id = any(p_line_ids) and balance_due <> 0) then
    v_ref := core.next_number('accounting.matching', v_company);
    update accounting.journal_line set matching_ref = v_ref where id = any(p_line_ids);
  end if;
  for v_entry in select distinct journal_entry_id from accounting.journal_line where id = any(p_line_ids) loop
    perform accounting.refresh_payment_state(v_entry);
  end loop;
  return v_ref;
end $$;
comment on function accounting.reconcile(bigint[]) is '@action Match open debit and credit journal lines of one account (oldest first), e.g. an invoice with a payment or a credit note. Lines in the same foreign currency are matched in that currency; lines in two different currencies (one of them foreign) are matched on their value at the settlement date; the realised exchange gain or loss is posted automatically, and so are the cash-basis tax entries of invoices with taxes due on payment. Updates residual amounts and invoice payment states. Returns the matching code when the group is fully reconciled, else null.';

create function accounting.unreconcile(p_line_ids bigint[]) returns int language plpgsql set app.action = 'on' as $$
declare r accounting.reconciliation; n int := 0; v_entry bigint; v_all bigint[] := p_line_ids;
begin
  perform core.require('accounting', 'write');
  perform core.require_row('accounting.journal_line', x, 'write') from unnest(p_line_ids) x;
  for r in select * from accounting.reconciliation where debit_line_id = any(p_line_ids) or credit_line_id = any(p_line_ids) for update loop
    update accounting.journal_line set balance_due = balance_due + r.amount + greatest(r.exchange_difference, 0),
           foreign_balance_due = foreign_balance_due + r.debit_amount_currency, matching_ref = null where id = r.debit_line_id;
    update accounting.journal_line set balance_due = balance_due - r.amount - greatest(-r.exchange_difference, 0),
           foreign_balance_due = foreign_balance_due - r.credit_amount_currency, matching_ref = null where id = r.credit_line_id;
    v_all := v_all || r.debit_line_id || r.credit_line_id;
    delete from accounting.reconciliation where id = r.id;
    if r.exchange_entry_id is not null then
      perform core.trust_begin(); perform accounting.journal_entry_reverse(r.exchange_entry_id, current_date, 'unreconciled', true); perform core.trust_end();
    end if;
    if r.cash_basis_entry_id is not null then
      perform core.trust_begin(); perform accounting.journal_entry_reverse(r.cash_basis_entry_id, current_date, 'unreconciled', true); perform core.trust_end();
    end if;
    n := n + 1;
  end loop;
  for v_entry in select distinct journal_entry_id from accounting.journal_line where id = any(v_all) loop
    perform accounting.refresh_payment_state(v_entry);
  end loop;
  return n;
end $$;
comment on function accounting.unreconcile(bigint[]) is '@action Undo every reconciliation involving the given journal lines, reversing any exchange-difference and cash-basis tax entries they produced. Returns the number of matches removed.';

create function accounting.journal_entry_reverse(p_journal_entry_id bigint, p_date date default current_date, p_reason text default null, p_post boolean default true)
returns bigint language plpgsql set app.action = 'on' as $$
declare m accounting.journal_entry; v_new bigint; v_type text;
begin
  perform core.require_row('accounting.journal_entry', p_journal_entry_id, 'write');
  select * into m from accounting.journal_entry where id = p_journal_entry_id;
  if m.state <> 'posted' then perform core.fail('entry_not_posted', 'only posted entries can be reversed'); end if;
  v_type := case m.type when 'customer_invoice' then 'customer_credit_note' when 'vendor_bill' then 'vendor_credit_note'
                        when 'customer_credit_note' then 'customer_invoice' when 'vendor_credit_note' then 'vendor_bill' else m.type end;
  insert into accounting.journal_entry (company_id, journal_id, type, date, invoiced_on, party_id, shipping_party_id, payment_term_id,
                               tax_regime_id, currency_id, ref, owner_id, origin, reversed_entry_id)
  values (m.company_id, m.journal_id, v_type, p_date, case when m.type <> 'entry' then p_date end, m.party_id, m.shipping_party_id, null,
          m.tax_regime_id, m.currency_id, format('Reversal of %s%s', m.name, coalesce(': ' || p_reason, '')), m.owner_id, m.name, m.id)
  returning id into v_new;
  if m.type = 'entry' then
    insert into accounting.journal_line (journal_entry_id, company_id, kind, account_id, party_id, name, debit, credit, currency_id, foreign_amount, analytic_distribution,
                                         tax_id, tax_base, tax_tags, tax_distribution_id, cash_basis_line_id)
    select v_new, company_id, kind, account_id, party_id, name, credit, debit, currency_id, -foreign_amount, analytic_distribution,
           tax_id, -tax_base, tax_tags, tax_distribution_id, cash_basis_line_id
      from accounting.journal_line where journal_entry_id = m.id order by id;
  else
    insert into accounting.journal_line (journal_entry_id, company_id, kind, account_id, name, variant_id, unit_id, quantity, unit_price, discount, tax_ids, analytic_distribution, sequence,
                                         purchase_order_line_id)
    select v_new, company_id, kind, account_id, name, variant_id, unit_id, quantity, unit_price, discount, tax_ids, analytic_distribution, sequence,
           purchase_order_line_id   -- a refund of a purchase order's bill makes it billable again (sql/07_purchasing.sql)
      from accounting.journal_line where journal_entry_id = m.id and kind in ('product','section','note') order by sequence, id;
  end if;
  if p_post then
    perform core.trust_begin(); perform accounting.journal_entry_post(v_new); perform core.trust_end();
    perform core.trust_begin(); perform accounting.reconcile(array_agg(l.id)) from accounting.journal_line l join accounting.account a on a.id = l.account_id
      where l.journal_entry_id in (m.id, v_new) and a.type in ('receivable','payable') and l.balance_due <> 0
      having count(*) > 1; perform core.trust_end();
    perform accounting.refresh_payment_state(m.id);
  end if;
  return v_new;
end $$;
comment on function accounting.journal_entry_reverse(bigint, date, text, boolean) is '@action Create the reversing entry of a posted entry — a credit note for an invoice, a refund for a bill. With p_post it is posted and reconciled with the original. Returns the new entry id. [when state in (posted)]';

create function accounting.payment_post(p_payment_id bigint) returns bigint language plpgsql set app.action = 'on' as $$
declare p accounting.payment; j accounting.journal; v_entry bigint; v_liq bigint; v_cp bigint; v_bal numeric; v_ccur bigint; v_sign int;
begin
  perform core.require_row('accounting.payment', p_payment_id, 'write');
  select * into p from accounting.payment where id = p_payment_id for update;
  if p.state <> 'draft' then perform core.fail('payment_not_draft', 'payment is already posted or cancelled'); end if;
  if p.amount = 0 then perform core.fail('payment_zero', 'payment amount must be positive'); end if;
  select * into j from accounting.journal where id = p.journal_id;
  if j.type not in ('bank','cash','credit') then perform core.fail('journal_type', 'payments need a bank, cash or credit-card journal'); end if;
  v_liq := coalesce((select outstanding_account_id from accounting.payment_method where id = p.payment_method_id), j.default_account_id);
  v_cp := coalesce(p.counterpart_account_id,
            (select case p.counterparty_kind when 'customer' then receivable_account_id else payable_account_id end
               from accounting.party_terms where party_id = core.account_holder(p.party_id) and company_id = p.company_id),
            accounting.setting_id(p.company_id, case p.counterparty_kind when 'customer' then 'receivable_account_id' else 'payable_account_id' end));
  if v_liq is null or v_cp is null then perform core.fail('missing_account', 'journal liquidity account or party account missing'); end if;
  select currency_id into v_ccur from core.company where id = p.company_id;
  v_bal := core.convert(p.amount, p.currency_id, v_ccur, p.company_id, p.date);
  v_sign := case p.direction when 'inbound' then 1 else -1 end;
  insert into accounting.journal_entry (company_id, journal_id, type, date, party_id, currency_id, ref)
  values (p.company_id, p.journal_id, 'entry', p.date, p.party_id, p.currency_id, p.memo) returning id into v_entry;
  insert into accounting.journal_line (journal_entry_id, company_id, account_id, party_id, name, debit, credit, currency_id, foreign_amount)
  values (v_entry, p.company_id, v_liq, p.party_id, coalesce(p.memo, 'Payment'), greatest(v_sign * v_bal, 0), greatest(-v_sign * v_bal, 0), p.currency_id, v_sign * p.amount),
         (v_entry, p.company_id, v_cp,  p.party_id, coalesce(p.memo, 'Payment'), greatest(-v_sign * v_bal, 0), greatest(v_sign * v_bal, 0), p.currency_id, -v_sign * p.amount);
  perform core.trust_begin(); update accounting.payment set state = 'posted', journal_entry_id = v_entry,
         name = accounting.journal_entry_post(v_entry), counterpart_account_id = v_cp where id = p.id; perform core.trust_end();
  perform core.emit('accounting.payment.posted', 'accounting.payment', p.id, jsonb_build_object('amount', p.amount, 'direction', p.direction), p.company_id);
  return v_entry;
end $$;
comment on function accounting.payment_post(bigint) is '@action Post a draft payment: creates and posts its journal entry (bank/cash account against the party''s receivable or payable account). Returns the journal entry id. [when state in (draft)]';

create function accounting.early_discount_entry(p_journal_entry_id bigint, p_date date, p_journal_id bigint default null)
returns bigint language plpgsql set app.action = 'on' as $$
declare m accounting.journal_entry; v_entry bigint; v_acc bigint; v_amt numeric; v_bal numeric;
begin
  select * into m from accounting.journal_entry where id = p_journal_entry_id;
  select account_id into v_acc from accounting.journal_line where journal_entry_id = m.id and kind = 'payment_term' order by id limit 1;
  select sum(amount), sum(balance) into v_amt, v_bal from accounting.early_discount_lines(m.id);
  if v_amt is null or v_amt = 0 then return null; end if;
  insert into accounting.journal_entry (company_id, journal_id, type, date, party_id, currency_id, ref)
  values (m.company_id, coalesce(accounting.setting_id(m.company_id, 'misc_journal_id'), p_journal_id), 'entry', p_date, m.party_id, m.currency_id,
          'Early payment discount on ' || coalesce(m.name, ''))
  returning id into v_entry;
  -- the discount takes back its share of each base and tax amount (opposite sign), against the receivable/payable
  insert into accounting.journal_line (journal_entry_id, company_id, account_id, party_id, name, debit, credit, currency_id, foreign_amount, tax_id, tax_tags)
  select v_entry, m.company_id, x.account_id, m.party_id, 'Early payment discount', greatest(-x.balance, 0), greatest(x.balance, 0), m.currency_id, -x.amount, x.tax_id, x.tax_tags
    from accounting.early_discount_lines(m.id) x;
  insert into accounting.journal_line (journal_entry_id, company_id, account_id, party_id, name, debit, credit, currency_id, foreign_amount)
  values (v_entry, m.company_id, v_acc, m.party_id, 'Early payment discount', greatest(v_bal, 0), greatest(-v_bal, 0), m.currency_id, v_amt);
  perform core.trust_begin(); perform accounting.journal_entry_post(v_entry); perform core.trust_end();
  perform core.emit('accounting.journal_entry.early_discount_applied', 'accounting.journal_entry', m.id,
                    jsonb_build_object('discount_entry_id', v_entry, 'discount', abs(v_amt)), m.company_id);
  return v_entry;
end $$;
comment on function accounting.early_discount_entry(bigint, date, bigint) is 'Posts the early-payment discount of an invoice or bill (base and tax reduced in proportion, see accounting.early_discount_lines) against its receivable/payable. Used by accounting.register_payment. Returns the entry id.';

create function accounting.register_payment(
  p_journal_entry_ids bigint[], p_journal_id bigint, p_amount numeric default null,
  p_date date default current_date, p_memo text default null, p_payment_method_id bigint default null, p_currency_id bigint default null)
returns bigint language plpgsql as $$
declare v record; v_pay bigint; v_entry bigint; v_lines bigint[]; v_acc bigint; v_cur bigint; v_amount numeric;
        v_disc_due numeric; v_any boolean; v_inv bigint; v_de bigint;
begin
  perform core.require('accounting', 'write');
  perform core.require_row('accounting.journal_entry', x, 'read') from unnest(p_journal_entry_ids) x;
  -- clerks paying the same invoice at once: the second waits here, then reads what the first left due (nothing_to_pay)
  perform 1 from accounting.journal_entry where id = any(p_journal_entry_ids) order by id for update;
  select count(distinct (m.company_id, core.account_holder(m.party_id), m.currency_id, m.type like 'customer_%' = (m.type not like '%credit_note'))) as n,
         min(m.company_id) as company_id, min(m.party_id) as party_id, min(m.currency_id) as currency_id,
         sum(case when m.type in ('customer_invoice','vendor_credit_note','customer_receipt') then m.balance_due else -m.balance_due end) as due,
         string_agg(m.name, ', ') as names, bool_and(m.state = 'posted') as all_posted,
         (array_agg(m.type))[1] as type
    into v from accounting.journal_entry m where m.id = any(p_journal_entry_ids) and m.type <> 'entry';
  if v.n is null or v.n = 0 then perform core.fail('not_found', 'no invoice found for the given ids'); end if;
  if v.n > 1 then perform core.fail('payment_mixed', 'invoices paid together must share company, party, currency and direction'); end if;
  if not v.all_posted then perform core.fail('entry_not_posted', 'only posted invoices can be paid'); end if;
  if v.due = 0 then perform core.fail('nothing_to_pay', 'the invoices are already fully paid'); end if;
  if not exists (select 1 from accounting.journal where id = p_journal_id and company_id = v.company_id) then
    perform core.fail('not_found', format('journal %s not found in the company of the invoices', p_journal_id), null, 'journal_id');
  end if;
  if p_payment_method_id is not null and not exists (select 1 from accounting.payment_method where id = p_payment_method_id and journal_id = p_journal_id) then
    perform core.fail('not_found', format('payment method %s not found on the journal', p_payment_method_id), null, 'payment_method_id');
  end if;
  select array_agg(l.id), min(l.account_id) into v_lines, v_acc
    from accounting.journal_line l where l.journal_entry_id = any(p_journal_entry_ids) and l.kind = 'payment_term' and l.balance_due <> 0;
  v_cur := coalesce(p_currency_id, v.currency_id);
  -- early-payment discount: invoices still fully open, paid in their own currency on or before their discount date.
  -- It applies when the amount is omitted or equals the discounted total.
  if v_cur = v.currency_id then
    select sum(case when m.type in ('customer_invoice','vendor_credit_note','customer_receipt') then 1 else -1 end
               * case when e.ok then m.early_discount_total else m.balance_due end), bool_or(e.ok)
      into v_disc_due, v_any
      from accounting.journal_entry m
      cross join lateral (select m.early_discount_total is not null and p_date <= m.early_discount_on and m.balance_due = m.gross_total as ok) e
     where m.id = any(p_journal_entry_ids) and m.type <> 'entry';
    if v_any and (p_amount is null or p_amount = abs(v_disc_due)) then
      for v_inv in select m.id from accounting.journal_entry m
                    where m.id = any(p_journal_entry_ids) and m.early_discount_total is not null and p_date <= m.early_discount_on and m.balance_due = m.gross_total loop
        v_de := accounting.early_discount_entry(v_inv, p_date, p_journal_id);
        v_lines := v_lines || array(select id from accounting.journal_line where journal_entry_id = v_de and account_id = v_acc);
      end loop;
      v_amount := abs(v_disc_due);
    end if;
  end if;
  v_amount := coalesce(v_amount, p_amount, core.convert(abs(v.due), v.currency_id, v_cur, v.company_id, p_date));
  insert into accounting.payment (company_id, direction, counterparty_kind, party_id, amount, currency_id, date, journal_id, payment_method_id, memo, counterpart_account_id)
  values (v.company_id, case when v.due > 0 then 'inbound' else 'outbound' end,
          case when v.type like 'customer_%' then 'customer' else 'supplier' end,
          v.party_id, v_amount, v_cur, p_date, p_journal_id, p_payment_method_id, coalesce(p_memo, v.names), v_acc)
  returning id into v_pay;
  perform core.trust_begin(); v_entry := accounting.payment_post(v_pay); perform core.trust_end();
  perform core.trust_begin(); perform accounting.reconcile(v_lines || (select array_agg(id) from accounting.journal_line where journal_entry_id = v_entry and account_id = v_acc)); perform core.trust_end();
  return v_pay;
end $$;
comment on function accounting.register_payment(bigint[], bigint, numeric, date, text, bigint, bigint) is '@action Pay one or more posted invoices/bills of the same party through a bank or cash journal: creates and posts the payment and reconciles it with the invoices. p_amount defaults to the full open amount (a smaller amount leaves the invoices partially paid). Within the early-payment discount period of the payment term, an invoice still fully open is settled by its discounted total (the default amount): the discount is booked with base and tax reduced in proportion. The payment is in the invoice currency unless p_currency_id says otherwise (another foreign currency included); exchange differences are posted automatically. Returns the payment id. [when state in (posted); payment_status in (not_paid, partial)]';

create function accounting.statement_line_reconcile(p_line_id bigint, p_journal_line_ids bigint[] default '{}', p_writeoff_account_id bigint default null)
returns bigint language plpgsql set app.action = 'on' as $$
declare s accounting.bank_statement_line; j accounting.journal; v_entry bigint; v_rest numeric; l record; v_use numeric; v_new bigint; v_pairs bigint[][] := '{}';
        v_ccy bigint; v_scur bigint; v_foreign boolean; v_avail numeric; v_bal numeric; v_sum numeric;
begin
  perform core.require_row('accounting.bank_statement_line', p_line_id, 'write');
  select * into s from accounting.bank_statement_line where id = p_line_id for update;
  if s.is_reconciled then perform core.fail('already_reconciled', 'statement line is already reconciled'); end if;
  select * into j from accounting.journal where id = s.journal_id;
  if exists (select 1 from unnest(p_journal_line_ids) x
              where not exists (select 1 from accounting.journal_line jl where jl.id = x and jl.company_id = s.company_id)) then
    perform core.fail('not_found', 'some journal lines do not exist in the company of the statement line', null, 'journal_line_ids');
  end if;
  select currency_id into v_ccy from core.company where id = s.company_id;
  v_scur := coalesce(s.currency_id, j.currency_id, v_ccy);
  v_foreign := v_scur <> v_ccy;
  -- case 1: the money movement is already booked on the bank account (posted payments): link it when the bank lines add up
  -- to the statement line and no other statement line holds them
  if exists (select 1 from accounting.journal_line where id = any(p_journal_line_ids) and account_id = j.default_account_id) then
    if exists (select 1 from accounting.journal_line jl join accounting.journal_entry m on m.id = jl.journal_entry_id
                where jl.id = any(p_journal_line_ids) and (jl.account_id <> j.default_account_id or m.state <> 'posted')) then
      perform core.fail('link_invalid', 'a statement line links to posted lines on its journal''s bank account only',
                        'Pass the bank lines of the payments it settles, or the open invoice lines to book it against.', 'journal_line_ids');
    end if;
    select sum(case when jl.currency_id = v_scur then jl.foreign_amount when v_scur = v_ccy then jl.debit - jl.credit end) into v_sum
      from accounting.journal_line jl where jl.id = any(p_journal_line_ids);
    if v_sum is distinct from s.amount then
      perform core.fail('link_amount', format('the linked lines add up to %s, the statement line is %s', coalesce(v_sum::text, 'an amount in another currency'), s.amount),
                        'Pass the bank lines whose amounts add up to the statement line.', 'journal_line_ids');
    end if;
    if exists (select 1 from accounting.journal_line jl
                where jl.id = any(p_journal_line_ids)
                  and (exists (select 1 from accounting.bank_statement_link k where k.journal_entry_id = jl.journal_entry_id and k.statement_line_id <> s.id)
                       or exists (select 1 from accounting.bank_statement_line o where o.journal_entry_id = jl.journal_entry_id and o.id <> s.id and o.is_reconciled))) then
      perform core.fail('link_used', 'a linked line is already reconciled with another statement line', 'Undo that reconciliation first (bank_line_unreconcile).', 'journal_line_ids');
    end if;
    select journal_entry_id into v_entry from accounting.journal_line where id = p_journal_line_ids[1];
    update accounting.bank_statement_line set is_reconciled = true, journal_entry_id = v_entry where id = s.id;
    insert into accounting.bank_statement_link (company_id, statement_line_id, journal_entry_id)
    select distinct s.company_id, s.id, journal_entry_id from accounting.journal_line where id = any(p_journal_line_ids);
    return v_entry;
  end if;
  -- case 2: book the bank entry against open receivable/payable items (or a write-off account).
  -- Amounts are allocated in the statement currency; company-currency values use the rate of the statement date.
  if p_writeoff_account_id is not null and not exists (select 1 from accounting.account a where a.id = p_writeoff_account_id and a.company_id = s.company_id
                                                          and a.active and a.type not in ('liquidity', 'credit_card')) then
    perform core.fail('writeoff_account_invalid', format('account %s is not an active account of the company that takes a write-off', p_writeoff_account_id),
                      'Pick an active expense, income or suspense account of the company.', 'writeoff_account_id');
  end if;
  insert into accounting.journal_entry (company_id, journal_id, type, date, party_id, currency_id, ref)
  values (s.company_id, s.journal_id, 'entry', s.date, s.party_id, v_scur, s.label) returning id into v_entry;
  v_bal := core.convert(s.amount, v_scur, v_ccy, s.company_id, s.date);
  insert into accounting.journal_line (journal_entry_id, company_id, account_id, party_id, name, debit, credit, currency_id, foreign_amount)
  values (v_entry, s.company_id, j.default_account_id, s.party_id, s.label, greatest(v_bal, 0), greatest(-v_bal, 0), v_scur, s.amount);
  v_rest := s.amount;
  for l in select * from accounting.journal_line where id = any(p_journal_line_ids) order by coalesce(due_on, date), id loop
    exit when v_rest = 0;
    -- open amount valued in the statement currency at the statement date (a foreign item at its current value;
    -- accounting.reconcile then books the exchange difference against its booked value)
    v_avail := case when l.currency_id = v_scur then l.foreign_balance_due
                    when l.currency_id <> v_ccy and l.foreign_balance_due <> 0 then core.convert(l.foreign_balance_due, l.currency_id, v_scur, s.company_id, s.date)
                    else core.convert(l.balance_due, v_ccy, v_scur, s.company_id, s.date) end;
    v_use := case when s.amount > 0 then least(v_rest, greatest(v_avail, 0)) else greatest(v_rest, least(v_avail, 0)) end;
    continue when v_use = 0;
    v_bal := core.convert(v_use, v_scur, v_ccy, s.company_id, s.date);
    insert into accounting.journal_line (journal_entry_id, company_id, account_id, party_id, name, debit, credit, currency_id, foreign_amount)
    values (v_entry, s.company_id, l.account_id, l.party_id, s.label, greatest(-v_bal, 0), greatest(v_bal, 0), v_scur, -v_use) returning id into v_new;
    v_pairs := v_pairs || array[[l.id, v_new]];
    v_rest := v_rest - v_use;
  end loop;
  if v_rest <> 0 then
    if coalesce(p_writeoff_account_id, j.suspense_account_id) is null then
      perform core.fail('amount_unmatched', format('%s of the statement line is not matched', v_rest), 'Pass more open items or a write-off account.');
    end if;
    -- remainder in company currency = whatever balances the entry (absorbs rounding)
    select -sum(debit - credit) into v_bal from accounting.journal_line where journal_entry_id = v_entry;
    insert into accounting.journal_line (journal_entry_id, company_id, account_id, party_id, name, debit, credit, currency_id, foreign_amount)
    values (v_entry, s.company_id, coalesce(p_writeoff_account_id, j.suspense_account_id), s.party_id, s.label, greatest(v_bal, 0), greatest(-v_bal, 0), v_scur, -v_rest);
  end if;
  perform core.trust_begin(); perform accounting.journal_entry_post(v_entry); perform core.trust_end();
  for i in 1 .. coalesce(array_length(v_pairs, 1), 0) loop
    perform core.trust_begin(); perform accounting.reconcile(array[v_pairs[i][1], v_pairs[i][2]]); perform core.trust_end();
  end loop;
  update accounting.bank_statement_line set is_reconciled = true, journal_entry_id = v_entry where id = s.id;
  insert into accounting.bank_statement_link (company_id, statement_line_id, journal_entry_id) values (s.company_id, s.id, v_entry);
  return v_entry;
end $$;
comment on function accounting.statement_line_reconcile(bigint, bigint[], bigint) is '@action Reconcile a bank statement line: either link it to already-posted payments (pass their bank journal lines: they must add up to the statement line and not be reconciled with another one), or book it against open invoice/bill lines (pass their receivable/payable journal lines), sending any remainder to a write-off account. Works for foreign-currency bank accounts and foreign-currency invoices; exchange differences are posted automatically. Returns the journal entry id.';

create function accounting.transaction_done(p_transaction_id bigint, p_provider_ref text default null) returns bigint language plpgsql set app.action = 'on' as $$
declare t accounting.payment_transaction; pr accounting.payment_provider; v_pay bigint; v_inv bigint[];
begin
  perform core.require('accounting', 'write');
  perform core.require_row('accounting.payment_transaction', p_transaction_id, 'write');
  select * into t from accounting.payment_transaction where id = p_transaction_id for update;
  if t.state = 'done' then return t.payment_id; end if;
  select * into pr from accounting.payment_provider where id = t.provider_id;
  if pr.journal_id is null then perform core.fail('provider_journal', 'payment provider has no journal'); end if;
  if t.entity = 'accounting.journal_entry' then v_inv := array[t.entity_id]; end if;
  if v_inv is not null and exists (select 1 from accounting.journal_entry where id = t.entity_id and state = 'posted' and balance_due > 0) then
    perform core.trust_begin(); v_pay := accounting.register_payment(v_inv, pr.journal_id, t.amount, current_date, t.reference); perform core.trust_end();
  else
    insert into accounting.payment (company_id, direction, counterparty_kind, party_id, amount, currency_id, journal_id, memo)
    values (t.company_id, 'inbound', 'customer', t.party_id, t.amount, t.currency_id, pr.journal_id, t.reference) returning id into v_pay;
    perform core.trust_begin(); perform accounting.payment_post(v_pay); perform core.trust_end();
  end if;
  update accounting.payment set transaction_id = t.id where id = v_pay;
  update accounting.payment_transaction set state = 'done', payment_id = v_pay, provider_ref = coalesce(p_provider_ref, provider_ref) where id = t.id;
  perform core.emit('accounting.payment_transaction.done', coalesce(t.entity, 'accounting.payment_transaction'), coalesce(t.entity_id, t.id),
                    jsonb_build_object('transaction_id', t.id, 'amount', t.amount), t.company_id);
  return v_pay;
end $$;
comment on function accounting.transaction_done(bigint, text) is '@action Confirm an online payment transaction (called from the provider webhook): books the payment and, when the transaction targets a posted invoice, reconciles it. Returns the payment id.';

create function accounting.revalue_open_items(p_company_id bigint default core.company_id(), p_as_of date default current_date, p_reverse boolean default true)
returns bigint language plpgsql set app.action = 'on' as $$
declare v_ccy bigint; v_dec int; v_journal bigint; v_gain bigint; v_loss bigint; v_entry bigint; r record; v_total numeric := 0; v_rev bigint;
begin
  perform core.require('accounting', 'write');
  perform accounting.require_company(p_company_id);
  select co.currency_id, cu.decimals into v_ccy, v_dec from core.company co join core.currency cu on cu.id = co.currency_id where co.id = p_company_id;
  v_journal := coalesce(accounting.setting_id(p_company_id, 'exchange_journal_id'), accounting.setting_id(p_company_id, 'misc_journal_id'));
  v_gain := accounting.setting_id(p_company_id, 'exchange_gain_account_id'); v_loss := accounting.setting_id(p_company_id, 'exchange_loss_account_id');
  if v_journal is null or v_gain is null or v_loss is null then
    perform core.fail('missing_account', 'exchange journal or gain/loss accounts are not configured');
  end if;
  perform accounting.check_lock_date(p_company_id, p_as_of, 'general');
  for r in
    -- open receivables/payables in foreign currency, and balances of foreign-currency liquidity accounts
    select x.account_id, x.currency_id, sum(x.cur) as cur, sum(x.bal) as bal
      from (select l.account_id, l.currency_id, l.foreign_balance_due as cur, l.balance_due as bal
              from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
              join accounting.account a on a.id = l.account_id and a.type in ('receivable','payable')
             where l.company_id = p_company_id and l.currency_id <> v_ccy and l.balance_due <> 0 and l.date <= p_as_of
            union all
            select l.account_id, a.currency_id, l.foreign_amount, l.debit - l.credit
              from accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
              join accounting.account a on a.id = l.account_id and a.type in ('liquidity','credit_card') and a.currency_id is not null and a.currency_id <> v_ccy
             where l.company_id = p_company_id and l.currency_id = a.currency_id and l.date <= p_as_of) x
     group by 1, 2
    having round(sum(x.cur) / core.rate(x.currency_id, p_company_id, p_as_of), v_dec) <> sum(x.bal)
  loop
    if v_entry is null then
      insert into accounting.journal_entry (company_id, journal_id, type, date, currency_id, ref)
      values (p_company_id, v_journal, 'entry', p_as_of, v_ccy, 'Currency revaluation ' || p_as_of) returning id into v_entry;
    end if;
    -- adjustment brings the account to its value at the closing rate
    insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, debit, credit, currency_id, foreign_amount)
    select v_entry, p_company_id, r.account_id, 'Revaluation ' || c.code || ' @ ' || core.rate(r.currency_id, p_company_id, p_as_of),
           greatest(adj, 0), greatest(-adj, 0), r.currency_id, 0
      from core.currency c, (select round(r.cur / core.rate(r.currency_id, p_company_id, p_as_of), v_dec) - r.bal as adj) a where c.id = r.currency_id;
    v_total := v_total + round(r.cur / core.rate(r.currency_id, p_company_id, p_as_of), v_dec) - r.bal;
  end loop;
  if v_entry is null then return null; end if;
  insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, debit, credit)
  values (v_entry, p_company_id, case when v_total > 0 then v_gain else v_loss end, 'Unrealised exchange ' || case when v_total > 0 then 'gain' else 'loss' end,
          greatest(-v_total, 0), greatest(v_total, 0));
  perform core.trust_begin(); perform accounting.journal_entry_post(v_entry); perform core.trust_end();
  -- the adjustment is provisional: it never becomes an open item, and is normally reversed the next day
  update accounting.journal_line set balance_due = 0, foreign_balance_due = 0 where journal_entry_id = v_entry;
  if p_reverse then
    perform core.trust_begin(); v_rev := accounting.journal_entry_reverse(v_entry, p_as_of + 1, 'automatic reversal', true); perform core.trust_end();
    update accounting.journal_line set balance_due = 0, foreign_balance_due = 0 where journal_entry_id = v_rev;
  end if;
  return v_entry;
end $$;
comment on function accounting.revalue_open_items(bigint, date, boolean) is '@action Period-end currency revaluation: restates open foreign-currency receivables/payables and foreign-currency bank balances at the rate of p_as_of, posting the unrealised gain or loss in one entry (reversed the following day unless p_reverse is false). Returns the entry id, or null when nothing needs adjusting.';

create function core.set_rates(p_rates jsonb, p_date date default current_date, p_company_id bigint default null) returns int
language plpgsql set app.action = 'on' as $$
declare n int;
begin
  perform core.require('accounting', 'write');
  -- rates of one company need access to it; rates shared by every company are platform data
  if p_company_id is null then perform core.require('core', 'admin'); else perform accounting.require_company(p_company_id); end if;
  if exists (select 1 from jsonb_each_text(p_rates) e where not exists (select 1 from core.currency c where c.code = e.key)) then
    perform core.fail('unknown_currency', format('unknown currency code(s): %s',
        (select string_agg(e.key, ', ') from jsonb_each_text(p_rates) e where not exists (select 1 from core.currency c where c.code = e.key))));
  end if;
  insert into core.currency_rate (currency_id, company_id, valid_from, rate)
  select c.id, p_company_id, p_date, e.value::numeric from jsonb_each_text(p_rates) e join core.currency c on c.code = e.key
  on conflict (currency_id, company_id, valid_from) do update set rate = excluded.rate;
  get diagnostics n = row_count;
  return n;
end $$;
comment on function core.set_rates(jsonb, date, bigint) is '@action Store exchange rates valid from a date: p_rates = {"USD": 1.0842, "GBP": 0.8571} as units of each currency per 1 unit of the company (base) currency. p_company_id null = shared by all companies with that base currency (needs core admin rights). Returns the number of rates stored. Feed it daily from your rate source (e.g. the ECB reference rates).';

-- =====================================================================
-- Reporting (report functions and SQL views)
-- =====================================================================
create function accounting.in_book(p_journal_id bigint, p_company_id bigint, p_book text) returns boolean language sql stable as $$
  -- statutory journals count everywhere; a book's journals only in that book's reports
  select j.book_id is null or (p_book is not null and j.book_id = (select b.id from accounting.book b where b.company_id = p_company_id and b.code = p_book))
    from accounting.journal j where j.id = p_journal_id
$$;
comment on function accounting.in_book(bigint, bigint, text) is 'Whether a journal''s entries count in the reports of a book: statutory journals always, a book''s journals only for that book (p_book, its code; null = the statutory books).';

create function accounting.trial_balance(p_company_id bigint, p_from date, p_to date, p_book text default null)
returns table (account_id bigint, code text, name text, type text, opening numeric, debit numeric, credit numeric, closing numeric)
language sql stable as $$
  select a.id, a.code, a.name, a.type,
         coalesce(sum(l.debit - l.credit) filter (where l.date < p_from), 0),
         coalesce(sum(l.debit) filter (where l.date >= p_from), 0),
         coalesce(sum(l.credit) filter (where l.date >= p_from), 0),
         coalesce(sum(l.debit - l.credit), 0)
    from accounting.account a
    left join (accounting.journal_line l join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
               and accounting.in_book(m.journal_id, m.company_id, p_book))
           on l.account_id = a.id and l.date <= p_to
   where a.company_id = p_company_id
   group by a.id order by a.code
$$;
comment on function accounting.trial_balance(bigint, date, date, text) is '@action The trial balance of a period: opening balance, period debit/credit and closing balance per account from posted entries. p_book (a book code, e.g. IFRS) adds that book''s adjustments to the statutory figures. Read-only.';

create domain accounting.ledger_side as text check (value in ('receivable', 'payable'));
comment on domain accounting.ledger_side is 'Which open items a report looks at: customers (receivable) or vendors (payable).';

create function accounting.aged_balance(p_company_id bigint, p_kind accounting.ledger_side default 'receivable', p_as_of date default current_date)
returns table (party_id bigint, company_name text, not_due numeric, days_1_30 numeric, days_31_60 numeric, days_61_90 numeric, older numeric, total numeric)
language sql stable as $$
  select p.id, p.name,
         coalesce(sum(l.balance_due) filter (where coalesce(l.due_on, l.date) >= p_as_of), 0),
         coalesce(sum(l.balance_due) filter (where p_as_of - coalesce(l.due_on, l.date) between 1 and 30), 0),
         coalesce(sum(l.balance_due) filter (where p_as_of - coalesce(l.due_on, l.date) between 31 and 60), 0),
         coalesce(sum(l.balance_due) filter (where p_as_of - coalesce(l.due_on, l.date) between 61 and 90), 0),
         coalesce(sum(l.balance_due) filter (where p_as_of - coalesce(l.due_on, l.date) > 90), 0),
         sum(l.balance_due)
    from accounting.journal_line l
    join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
    join accounting.account a on a.id = l.account_id
    left join core.party p on p.id = core.account_holder(l.party_id)
   where l.company_id = p_company_id and l.balance_due <> 0 and l.date <= p_as_of
     and a.type = case p_kind when 'payable' then 'payable' else 'receivable' end
   group by p.id, p.name order by 8 desc
$$;
comment on function accounting.aged_balance(bigint, accounting.ledger_side, date) is '@action Aged receivable (p_kind receivable) or payable balance per party in 30-day buckets by due date. Read-only.';

create function accounting.general_ledger(p_company_id bigint, p_from date, p_to date, p_account_code text default null, p_book text default null)
returns table (account_id bigint, account_code text, account_name text, date date, journal_code text, journal_entry_id bigint, entry_name text, ref text,
               party_id bigint, party_name text, label text, debit numeric, credit numeric, balance numeric, matching_ref text, journal_line_id bigint)
language sql stable as $$
  with opening as (
    select a.id, a.code, a.name, sum(l.debit - l.credit) as amount
      from accounting.journal_line l
      join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted' and accounting.in_book(m.journal_id, m.company_id, p_book)
      join accounting.account a on a.id = l.account_id
     where l.company_id = p_company_id and l.date < p_from and (p_account_code is null or a.code like p_account_code || '%')
     group by a.id having sum(l.debit - l.credit) <> 0),
  moves as (
    select a.id, a.code, a.name, l.date, j.code as journal_code, m.id as entry_id, m.name as entry_name, m.ref, l.party_id, p.name as party_name,
           coalesce(nullif(l.name, ''), m.ref, m.name) as label, l.debit, l.credit, l.matching_ref, l.id as line_id
      from accounting.journal_line l
      join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted' and accounting.in_book(m.journal_id, m.company_id, p_book)
      join accounting.journal j on j.id = m.journal_id
      join accounting.account a on a.id = l.account_id
      left join core.party p on p.id = l.party_id
     where l.company_id = p_company_id and l.date between p_from and p_to and (l.debit <> 0 or l.credit <> 0)
       and (p_account_code is null or a.code like p_account_code || '%'))
  select x.id, x.code, x.name, x.date, x.journal_code, x.entry_id, x.entry_name, x.ref, x.party_id, x.party_name, x.label, x.debit, x.credit,
         coalesce((select o.amount from opening o where o.id = x.id), 0)
           + sum(x.debit - x.credit) over (partition by x.id order by x.sort, x.date, x.entry_name, x.line_id),
         x.matching_ref, x.line_id
    from (select o.id, o.code, o.name, p_from as date, null::text as journal_code, null::bigint as entry_id, null::text as entry_name, null::text as ref,
                 null::bigint as party_id, null::text as party_name, 'Opening balance' as label, 0::numeric as debit, 0::numeric as credit,
                 null::text as matching_ref, null::bigint as line_id, 0 as sort from opening o
          union all
          select mv.id, mv.code, mv.name, mv.date, mv.journal_code, mv.entry_id, mv.entry_name, mv.ref, mv.party_id, mv.party_name, mv.label, mv.debit, mv.credit,
                 mv.matching_ref, mv.line_id, 1 from moves mv) x
   order by x.code, x.sort, x.date, x.entry_name, x.line_id
$$;
comment on function accounting.general_ledger(bigint, date, date, text, text) is '@action The general ledger of a period, per account: the opening balance at p_from (a first row with no entry) and every posted line from p_from to p_to with its journal, entry, partner and label, and the running balance (debit positive). p_account_code keeps the accounts whose code starts with it; p_book adds a book''s adjustments. Read-only.';

create function accounting.partner_ledger(p_company_id bigint, p_from date, p_to date, p_kind accounting.ledger_side default 'receivable', p_party_id bigint default null)
returns table (party_id bigint, party_name text, date date, journal_code text, journal_entry_id bigint, entry_name text, ref text, label text, due_on date,
               debit numeric, credit numeric, balance numeric, matching_ref text, open_amount numeric, journal_line_id bigint)
language sql stable as $$
  with l as (
    select core.account_holder(l.party_id) as holder, l.*, m.name as entry_name, m.ref as entry_ref, j.code as journal_code
      from accounting.journal_line l
      join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
      join accounting.journal j on j.id = m.journal_id
      join accounting.account a on a.id = l.account_id and a.type = case p_kind when 'payable' then 'payable' else 'receivable' end
     where l.company_id = p_company_id and l.date <= p_to and (l.debit <> 0 or l.credit <> 0)),
  opening as (
    select holder, sum(debit - credit) as amount from l where date < p_from and (p_party_id is null or holder = core.account_holder(p_party_id))
     group by holder having sum(debit - credit) <> 0)
  select x.holder, p.name, x.date, x.journal_code, x.entry_id, x.entry_name, x.ref, x.label, x.due_on, x.debit, x.credit,
         coalesce((select o.amount from opening o where o.holder is not distinct from x.holder), 0)
           + sum(x.debit - x.credit) over (partition by x.holder order by x.sort, x.date, x.entry_name, x.line_id),
         x.matching_ref, x.open_amount, x.line_id
    from (select o.holder, p_from as date, null::text as journal_code, null::bigint as entry_id, null::text as entry_name, null::text as ref,
                 'Opening balance' as label, null::date as due_on, 0::numeric as debit, 0::numeric as credit, null::text as matching_ref,
                 null::numeric as open_amount, null::bigint as line_id, 0 as sort from opening o
          union all
          select l.holder, l.date, l.journal_code, l.journal_entry_id, l.entry_name, l.entry_ref, coalesce(nullif(l.name, ''), l.entry_ref, l.entry_name),
                 l.due_on, l.debit, l.credit, l.matching_ref, l.balance_due, l.id, 1
            from l where l.date >= p_from and (p_party_id is null or l.holder = core.account_holder(p_party_id))) x
    left join core.party p on p.id = x.holder
   order by p.name, x.holder, x.sort, x.date, x.entry_name, x.line_id
$$;
comment on function accounting.partner_ledger(bigint, date, date, accounting.ledger_side, bigint) is '@action Customer (p_kind receivable) or vendor (payable) statement: per partner (or only p_party_id), the opening balance at p_from (a first row with no entry) and every posted receivable or payable line to p_to, with its due date, matching code, the amount still open on it, and the running balance (debit positive). Read-only.';

create function accounting.financial_report(p_report text, p_company_id bigint, p_from date, p_to date)
returns table (code text, name text, parent_code text, sequence int, amount numeric) language sql stable as $$
  select r.code, r.name, r.parent_code, r.sequence,
         r.sign * coalesce((select sum(l.debit - l.credit)
              from accounting.journal_line l
              join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted' and accounting.in_book(m.journal_id, m.company_id, null)
              join accounting.account a on a.id = l.account_id
             where l.company_id = p_company_id and l.date <= p_to
               -- balance-sheet lines are cumulative; tax-grid lines are always for the period
               and (l.date >= p_from or (cardinality(r.tax_tags) = 0 and a.type not in ('income', 'other_income', 'expense', 'other_expense', 'depreciation', 'cost_of_sales')))
               and (a.type = any(r.account_types)
                    or exists (select 1 from unnest(r.account_code_prefixes) x where a.code like x || '%')
                    or a.tags && r.account_tags
                    or l.tax_tags && r.tax_tags)), 0)
    from accounting.report_line r
   where r.report = p_report
   order by r.sequence, r.code
$$;
comment on function accounting.financial_report(text, bigint, date, date) is '@action Evaluate a configured financial statement (balance_sheet, profit_loss, tax_return ...) for a period: one amount per report line. Balance-sheet account types are cumulative to p_to. Read-only.';

create view accounting.invoice_analysis with (security_invoker = true) as
  select l.id, m.id as journal_entry_id, m.company_id, m.type, m.state, m.payment_status, m.invoiced_on, m.due_on,
         m.party_id, core.account_holder(m.party_id) as account_holder_id, m.owner_id, m.journal_id, m.currency_id,
         l.variant_id, v.product_id, p.category_id, l.account_id, l.quantity * case when m.type like '%credit_note' then -1 else 1 end as quantity,
         -(l.debit - l.credit) * case when m.type like 'vendor_%' then -1 else 1 end as net_total_company,
         pa.country_id
    from accounting.journal_line l
    join accounting.journal_entry m on m.id = l.journal_entry_id
    left join catalog.variant v on v.id = l.variant_id
    left join catalog.product p on p.id = v.product_id
    left join core.party pa on pa.id = m.party_id
   where m.type <> 'entry' and l.kind = 'product';
comment on view accounting.invoice_analysis is 'Invoice lines flattened for analysis (one row per product line, amounts in company currency, refunds negative).';

create view accounting.party_balance with (security_invoker = true) as
  select l.company_id, core.account_holder(l.party_id) as party_id,
         sum(l.balance_due) filter (where a.type = 'receivable') as receivable,
         -sum(l.balance_due) filter (where a.type = 'payable') as payable
    from accounting.journal_line l
    join accounting.journal_entry m on m.id = l.journal_entry_id and m.state = 'posted'
    join accounting.account a on a.id = l.account_id and a.type in ('receivable','payable')
   where l.party_id is not null
   group by 1, 2;
comment on view accounting.party_balance is 'Open receivable and payable amount per party and company (company currency).';
