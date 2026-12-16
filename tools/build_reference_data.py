#!/usr/bin/env python3
"""Build LeanERP reference data from public primary sources and our own authoring.

Outputs
  sql/90_reference_data.sql   currencies, countries, languages
  packs/{be,fr,lu,nl,gb}.json localisation packs (chart of accounts, taxes, tax regimes, defaults,
                              statutory balance sheet and profit-and-loss layouts)

Inputs (all under tools/refdata/)
  cldr.json             snapshot of Unicode CLDR JSON (Unicode License v3): names, currency symbols/digits,
                        territory -> currency, number symbols, writing direction
  phone_codes.json      snapshot of Google libphonenumber metadata (Apache-2.0): country calling codes
  address_formats.json  snapshot of Google libaddressinput address metadata (Apache-2.0): address layouts
  coa_<cc>.tsv          charts of accounts authored from the official legal texts (BE, FR, LU)
                        or authored by LeanERP (NL, GB)
  statements_<cc>.tsv   statutory balance sheet and profit-and-loss layouts (report lines), authored from the
                        official formats cited in STATEMENT_SOURCES; columns: report, code, parent, sign (+ debit
                        balance shown positive, - credit balance shown positive), account code prefixes, account
                        types (comma-separated), then the line name in English and its translations. Row order is
                        the display order. A line without prefixes or types is a total of its children.
  The tax tables, VAT-return box mappings, tax regimes and country groups are authored in this file.

Usage
  python3 -I tools/build_reference_data.py            build the outputs from the snapshots
  python3 -I tools/build_reference_data.py --fetch    refresh the snapshots from the pinned upstream releases first
Standard library only.
"""
import csv
import json
import os
import re
import sys
import urllib.request
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REFDATA = os.path.join(ROOT, 'tools', 'refdata')

CLDR_VERSION = '49.0.0'
CLDR_BASE = f'https://raw.githubusercontent.com/unicode-org/cldr-json/{CLDR_VERSION}/cldr-json'
LIBPHONENUMBER_VERSION = 'v9.0.45'
LIBPHONENUMBER_URL = f'https://raw.githubusercontent.com/google/libphonenumber/{LIBPHONENUMBER_VERSION}/resources/PhoneNumberMetadata.xml'
LIBADDRESSINPUT_COMMIT = '81eb9628382b07d371d8ea0b11badf7de3857fd5'
LIBADDRESSINPUT_URL = f'https://raw.githubusercontent.com/google/libaddressinput/{LIBADDRESSINPUT_COMMIT}/testdata/countryinfo.txt'

# ---------------------------------------------------------------------------------------------------------------------
# Authored facts
# ---------------------------------------------------------------------------------------------------------------------

# ISO 3166-1 alpha-2 codes are CLDR's two-letter territories minus the codes ISO reserves but does not assign to a
# country (exceptional reservations and CLDR macro-regions). XK (Kosovo) and XI (Northern Ireland, the VAT prefix used
# by HMRC and the EU since 2021) are user-assigned codes kept because invoices and VAT numbers use them.
NOT_COUNTRIES = {'AC', 'CP', 'CQ', 'DG', 'EA', 'IC', 'TA', 'EU', 'EZ', 'UN', 'QO', 'ZZ'}
EXTRA_COUNTRIES = {'XI': {'name': 'Northern Ireland', 'currency': 'GBP', 'phone': 44, 'like': 'GB'}}

# Treaty on European Union, art. 52 (member states since 1 February 2020).
EU = ['AT', 'BE', 'BG', 'CY', 'CZ', 'DE', 'DK', 'EE', 'ES', 'FI', 'FR', 'GR', 'HR', 'HU', 'IE', 'IT', 'LT', 'LU', 'LV',
      'MT', 'NL', 'PL', 'PT', 'RO', 'SE', 'SI', 'SK']
# Agreement on the European Economic Area: the EU plus Iceland, Liechtenstein and Norway.
EEA = sorted(EU + ['IS', 'LI', 'NO'])
# European Payments Council, EPC409-09 "EPC list of countries in the SEPA schemes' geographical scope", v8.0,
# 24 December 2025 (countries, plus the territories that have their own ISO code).
SEPA = sorted(EEA + ['AD', 'AL', 'CH', 'GB', 'MC', 'MD', 'ME', 'MK', 'RS', 'SM', 'VA',
                     'AX', 'BL', 'GF', 'GG', 'GI', 'GP', 'IM', 'JE', 'MF', 'MQ', 'PM', 'RE', 'YT'])

# Name of the consumption tax / tax number as the country's tax authority writes it on invoices. 'VAT' where the
# authority uses English, where several official languages compete, or where we are unsure.
VAT_LABELS = {
    'AT': 'USt', 'BE': 'VAT', 'BG': 'ДДС', 'CY': 'ΦΠΑ', 'CZ': 'DPH', 'DE': 'MwSt', 'DK': 'moms', 'EE': 'KMKR',
    'ES': 'IVA', 'FI': 'ALV', 'FR': 'TVA', 'GR': 'ΦΠΑ', 'HR': 'PDV', 'HU': 'ÁFA', 'IE': 'VAT', 'IT': 'IVA', 'LT': 'PVM',
    'LU': 'TVA', 'LV': 'PVN', 'MT': 'VAT', 'NL': 'BTW', 'PL': 'VAT', 'PT': 'IVA', 'RO': 'TVA', 'SE': 'moms', 'SI': 'DDV',
    'SK': 'DPH', 'GB': 'VAT', 'XI': 'VAT', 'CH': 'MWST', 'LI': 'MWST', 'NO': 'MVA', 'IS': 'VSK', 'MC': 'TVA',
    'AU': 'GST', 'NZ': 'GST', 'CA': 'GST', 'SG': 'GST', 'IN': 'GST', 'MY': 'SST', 'US': 'TIN',
    'MX': 'IVA', 'AR': 'IVA', 'CL': 'IVA', 'CO': 'IVA', 'EC': 'IVA', 'UY': 'IVA', 'PY': 'IVA', 'BO': 'IVA',
    'PE': 'IGV', 'BR': 'CNPJ', 'JP': 'JCT', 'ZA': 'VAT', 'AE': 'VAT', 'SA': 'VAT', 'TR': 'KDV', 'RS': 'PDV',
    'BA': 'PDV', 'ME': 'PDV', 'MK': 'ДДВ', 'AL': 'TVSH', 'XK': 'TVSH', 'MD': 'TVA', 'UA': 'ПДВ',
}

# Locales that ship active, and regional locales offered on top of each modern-coverage language's default locale.
ACTIVE_LANGUAGES = {'en_US', 'en_GB', 'nl_BE', 'nl_NL', 'fr_BE', 'fr_FR', 'de_DE'}
REGIONAL_LOCALES = ['en-GB', 'en-AU', 'en-CA', 'en-IE', 'en-IN', 'en-NZ', 'en-SG', 'en-ZA', 'fr-BE', 'fr-CA', 'fr-CH',
                    'fr-LU', 'de-AT', 'de-BE', 'de-CH', 'de-LU', 'nl-BE', 'it-CH', 'es-AR', 'es-CL', 'es-CO', 'es-MX',
                    'es-PE', 'es-US', 'pt-PT', 'sv-FI', 'zh-Hant', 'zh-Hant-HK', 'ar-SA', 'ar-AE', 'ar-MA']
# A currency's formatting (symbol, position) is taken from the locale of its home territory; EUR has none, Germany is used.
CURRENCY_HOME = {'EUR': 'DE', 'XAF': 'CM', 'XOF': 'SN', 'XCD': 'AG', 'XPF': 'PF', 'XCG': 'CW'}
CURRENCY_FIRST = ['EUR', 'USD', 'GBP']

DEFAULT_ADDRESS = '{street}\n{street2}\n{zip} {city}\n{country_name}'


# ---------------------------------------------------------------------------------------------------------------------
# Fetching the upstream snapshots (only with --fetch)
# ---------------------------------------------------------------------------------------------------------------------

def _get(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers={'User-Agent': 'leanerp-refdata'}), timeout=120) as r:
        return r.read()


def _cldr(path):
    try:
        return json.loads(_get(f'{CLDR_BASE}/{path}'))
    except Exception:
        return None


def _main(doc, loc):
    return next(iter(doc['main'].values())) if doc else None


def fetch():
    sup = lambda f: _cldr(f'cldr-core/supplemental/{f}.json')['supplemental']
    currency_data = sup('currencyData')['currencyData']
    likely = sup('likelySubtags')['likelySubtags']
    coverage = _cldr('cldr-core/coverageLevels.json')['effectiveCoverageLevels']
    available = set(_cldr('cldr-core/availableLocales.json')['availableLocales']['full'])
    en_terr = _main(_cldr('cldr-localenames-full/main/en/territories.json'), 'en')['localeDisplayNames']['territories']
    en_lang = _main(_cldr('cldr-localenames-full/main/en/languages.json'), 'en')['localeDisplayNames']['languages']
    en_curr = _main(_cldr('cldr-numbers-full/main/en/currencies.json'), 'en')['numbers']['currencies']

    def cldr_locale(lang, script, region):
        for cand in (f'{lang}-{region}', f'{lang}-{script}-{region}', lang):
            if cand in available:
                return cand
        return 'en'

    # countries and their currencies
    countries = {}
    for code, name in en_terr.items():
        if re.fullmatch(r'[A-Z]{2}', code) and code not in NOT_COUNTRIES and not code.startswith('X') or code == 'XK':
            current = [c for e in currency_data['region'].get(code, []) for c, v in e.items()
                       if '_to' not in v and v.get('_tender') != 'false']
            countries[code] = {'name': name, 'currency': current[0] if current else None}

    # currencies in current use, formatted as in their home territory
    used = sorted({c['currency'] for c in countries.values() if c['currency']})
    users = {}
    for code, c in countries.items():
        if c['currency']:
            users.setdefault(c['currency'], []).append(code)
    jobs = {}
    for cur in used:
        home = CURRENCY_HOME.get(cur) or (cur[:2] if cur[:2] in users[cur] else sorted(users[cur])[0])
        tag = likely.get(f'und-{home}', 'en-Latn-US').split('-')
        jobs[cur] = cldr_locale(tag[0], tag[1], home)
    locs = sorted(set(jobs.values()))
    with ThreadPoolExecutor(16) as ex:
        num = dict(zip(locs, ex.map(lambda l: _main(_cldr(f'cldr-numbers-full/main/{l}/numbers.json'), l)['numbers'], locs)))
        cur = dict(zip(locs, ex.map(lambda l: _main(_cldr(f'cldr-numbers-full/main/{l}/currencies.json'), l)['numbers']['currencies'], locs)))
    fractions = currency_data['fractions']
    currencies = {}
    for c in used:
        loc = jobs[c]
        symbol = re.sub('[‎‏؜]', '', cur[loc].get(c, {}).get('symbol', c)).strip() or c
        pattern = num[loc].get('currencyFormats-numberSystem-latn', {}).get('standard', '¤#,##0.00').split(';')[0]
        digit = min(i for i in (pattern.find('#'), pattern.find('0')) if i >= 0)
        currencies[c] = {'name': en_curr.get(c, {}).get('displayName', c), 'symbol': symbol,
                         'digits': int(fractions.get(c, fractions['DEFAULT'])['_digits']),
                         'position': 'before' if pattern.find('¤') < digit else 'after', 'locale': loc}

    # languages: every modern-coverage language in its default region, plus the regional locales above
    ids = [l for l in coverage if coverage[l] == 'modern' and re.fullmatch('[a-z]{2,3}', l) and l != 'und']
    ids += REGIONAL_LOCALES
    langs = {}
    for lid in ids:
        full = likely.get(lid) or likely.get(lid.split('-')[0])
        lang, script, region = full.split('-') if full.count('-') == 2 else (full.split('-')[0], None, lid.split('-')[-1])
        if lid.count('-') and re.fullmatch('[A-Z]{2}', lid.split('-')[-1]):
            region = lid.split('-')[-1]
        lang = {'no': 'nb'}.get(lang, lang)  # POSIX locales name Norwegian Bokmål nb_NO
        posix = f'{lang}_{region}'
        if posix not in langs:
            langs[posix] = {'cldr': lid if lid in available else lid.split('-')[0], 'lang': lang, 'region': region}
    llocs = sorted({v['cldr'] for v in langs.values()})
    with ThreadPoolExecutor(16) as ex:
        get = lambda pkg, f: lambda l: _main(_cldr(f'{pkg}/main/{l}/{f}.json'), l)
        lnum = dict(zip(llocs, ex.map(get('cldr-numbers-full', 'numbers'), llocs)))
        lnames = dict(zip(llocs, ex.map(get('cldr-localenames-full', 'languages'), llocs)))
        tnames = dict(zip(llocs, ex.map(get('cldr-localenames-full', 'territories'), llocs)))
        layout = dict(zip(llocs, ex.map(get('cldr-misc-full', 'layout'), llocs)))
    languages = {}
    for posix, v in sorted(langs.items()):
        l = v['cldr']
        sym = lnum[l]['numbers'].get('symbols-numberSystem-latn', {})
        native_lang = (lnames[l] or {}).get('localeDisplayNames', {}).get('languages', {}).get(v['lang'])
        native_terr = (tnames[l] or {}).get('localeDisplayNames', {}).get('territories', {}).get(v['region'])
        languages[posix] = {
            'name': f"{en_lang.get(v['lang'], v['lang'])} ({en_terr.get(v['region'], v['region'])})",
            'native': f'{native_lang} ({native_terr})' if native_lang and native_terr else None,
            'direction': 'rtl' if layout[l]['layout']['orientation']['characterOrder'] == 'right-to-left' else 'ltr',
            'decimal': sym.get('decimal', '.'), 'group': sym.get('group', ','), 'cldr_locale': l}

    _write_json('cldr.json', {'source': f'Unicode CLDR {CLDR_VERSION} (cldr-json), Unicode License v3',
                              'countries': countries, 'currencies': currencies, 'languages': languages})

    xml = _get(LIBPHONENUMBER_URL).decode()
    phones = {t: int(c) for t, c in re.findall(r'<territory id="([A-Z]{2})"[^>]*?countryCode="(\d+)"', xml)}
    _write_json('phone_codes.json', {'source': f'Google libphonenumber {LIBPHONENUMBER_VERSION} PhoneNumberMetadata.xml, Apache-2.0',
                                     'codes': dict(sorted(phones.items()))})

    formats = {}
    for line in _get(LIBADDRESSINPUT_URL).decode().splitlines():
        m = re.match(r'data/([A-Z]{2})=(\{.*\})$', line)
        if m:
            d = json.loads(m.group(2))
            keys = d.get('sub_keys', '').split('~') if d.get('sub_keys') else []
            formats[m.group(1)] = {'fmt': d.get('lfmt') or d.get('fmt'),
                                   'region_codes': bool(keys) and all(re.fullmatch('[A-Z0-9]{1,3}', k) for k in keys)}
    _write_json('address_formats.json', {'source': f'Google libaddressinput {LIBADDRESSINPUT_COMMIT[:12]} testdata/countryinfo.txt, Apache-2.0',
                                         'formats': {k: v for k, v in sorted(formats.items()) if v['fmt']}})


def _write_json(name, data):
    with open(os.path.join(REFDATA, name), 'w', encoding='utf-8') as f:
        json.dump(data, f, ensure_ascii=False, indent=1, sort_keys=False)
        f.write('\n')


def _read_json(name):
    with open(os.path.join(REFDATA, name), encoding='utf-8') as f:
        return json.load(f)


# ---------------------------------------------------------------------------------------------------------------------
# sql/90_reference_data.sql
# ---------------------------------------------------------------------------------------------------------------------

def address_format(google):
    """Google %-codes -> LeanERP placeholders. Recipient and organisation lines are left to core.format_address."""
    if not google:
        return DEFAULT_ADDRESS
    region = '{region_code}' if google['region_codes'] else '{region_name}'
    codes = {'A': '{street}\n{street2}', 'C': '{city}', 'S': region, 'Z': '{zip}', 'n': '\n', 'N': '', 'O': '', 'D': '', 'X': ''}
    out = re.sub(r'%(.)', lambda m: codes.get(m.group(1), ''), google['fmt'])
    lines = [l.strip(' ,-') if not re.search(r'\{', l) else l.strip() for l in out.split('\n')]
    lines = [l for l in lines if re.search(r'\{', l)]
    lines.append('{country_name}')
    return '\n'.join(lines)


def sql_str(s):
    if s is None:
        return 'null'
    s = str(s).replace("'", "''")
    return "E'" + s.replace('\\', '\\\\').replace('\n', '\\n') + "'" if ('\n' in s or '\\' in s) else f"'{s}'"


def norm_sep(s):
    return s.replace(' ', ' ').replace(' ', ' ').replace('’', "'")


def build_sql():
    cldr, phones, addr = _read_json('cldr.json'), _read_json('phone_codes.json')['codes'], _read_json('address_formats.json')['formats']
    cur = cldr['currencies']
    order = CURRENCY_FIRST + sorted(c for c in cur if c not in CURRENCY_FIRST)
    out = ['-- =====================================================================',
           '-- LeanERP · 90_reference_data — ISO countries (address format, VAT label, groups EU/EEA/SEPA),',
           '-- currencies and languages. GENERATED by tools/build_reference_data.py from Unicode CLDR ' + CLDR_VERSION + ',',
           '-- Google libphonenumber and libaddressinput metadata, and the official EU/EEA/EPC country lists.',
           '-- Do not edit by hand: change the generator or its snapshots in tools/refdata/ and regenerate.',
           '-- =====================================================================',
           'insert into core.currency (code, name, symbol, decimals, symbol_position) values']
    out.append(',\n'.join(f" ({sql_str(c)}, {sql_str(cur[c]['name'])}, {sql_str(cur[c]['symbol'])}, {cur[c]['digits']}, {sql_str(cur[c]['position'])})"
                          for c in order))
    out[-1] = out[-1] + '\non conflict (code) do nothing;\n'

    countries = dict(cldr['countries'])
    for code, x in EXTRA_COUNTRIES.items():
        countries[code] = {'name': x['name'], 'currency': x['currency']}
    first = ['BE', 'US']
    rows = []
    for code in first + sorted(c for c in countries if c not in first):
        c = countries[code]
        like = EXTRA_COUNTRIES.get(code, {}).get('like', code)
        groups = [g for g, members in (('EU', EU), ('EEA', EEA), ('SEPA', SEPA)) if code in members]
        currency = f"(select id from core.currency where code = '{c['currency']}')" if c['currency'] else 'null'
        phone = phones.get(code) or EXTRA_COUNTRIES.get(code, {}).get('phone')
        rows.append(f" ({sql_str(code)}, {sql_str(c['name'])}, {currency}, {phone if phone else 'null'}, {sql_str(VAT_LABELS.get(code, 'VAT'))}, "
                    f"{sql_str(address_format(addr.get(like)))}, '{{{','.join(groups)}}}')")
    out.append('insert into core.country (code, name, currency_id, phone_code, vat_label, address_format, groups) values')
    out.append(',\n'.join(rows) + '\non conflict (code) do nothing;\n')

    langs = cldr['languages']
    order = ['en_US'] + sorted((c for c in langs if c != 'en_US'), key=lambda c: (langs[c]['name'], c))
    rows = []
    for code in order:
        l = langs[code]
        name = l['name'] if not l['native'] or l['native'].lower() == l['name'].lower() or code.startswith('en_') else f"{l['name']} / {l['native']}"
        rows.append(f" ({sql_str(code)}, {sql_str(name)}, {sql_str(l['direction'])}, {sql_str(norm_sep(l['decimal']))}, "
                    f"{sql_str(norm_sep(l['group']))}, {'true' if code in ACTIVE_LANGUAGES else 'false'})")
    out.append('insert into core.language (code, name, direction, decimal_point, thousands_sep, active) values')
    out.append(',\n'.join(rows) + '\non conflict (code) do nothing;')
    with open(os.path.join(ROOT, 'sql', '90_reference_data.sql'), 'w', encoding='utf-8') as f:
        f.write('\n'.join(out) + '\n')
    missing = ACTIVE_LANGUAGES - set(langs)
    if missing:
        sys.exit(f'active languages missing from the CLDR snapshot: {sorted(missing)}')
    return len(cur), len(countries), len(langs)


# ---------------------------------------------------------------------------------------------------------------------
# Localisation packs
# ---------------------------------------------------------------------------------------------------------------------
# Tax keys are LeanERP's own: vat_<usage>_<rate>[_<variant>]. Intra-EU taxes carry "EU" in their key.
# Tags are the box identifiers of the country's VAT return. Where one box of the return has both a base and a tax
# column (FR CA3 rate lines, NL OB rubrieken), the tags are "<box>_base" and "<box>_tax".

LEGAL = {
    'eu_goods': 'Intra-Community supply of goods exempt from VAT (Article 138 of Directive 2006/112/EC).',
    'eu_services': 'Reverse charge: VAT payable by the customer (Articles 44 and 196 of Directive 2006/112/EC).',
    'export': 'Export outside the European Union exempt from VAT (Article 146 of Directive 2006/112/EC).',
    'outside_services': 'Service outside the scope of VAT here: place of supply is the customer\'s country (Article 44 of Directive 2006/112/EC).',
}

REGIME_NAMES = {
    'domestic': ('Domestic', {'fr': 'National', 'nl': 'Binnenland', 'de': 'Inland'}),
    'eu_b2b': ('Intra-Community', {'fr': 'Intracommunautaire', 'nl': 'Intracommunautair', 'de': 'Innergemeinschaftlich'}),
    'eu_b2c': ('EU B2C', {'fr': 'UE B2C (particuliers)', 'nl': 'EU B2C (particulieren)', 'de': 'EU B2C (Privatkunden)'}),
    'non_eu': ('Extra-Community', {'fr': 'Hors UE', 'nl': 'Buiten de EU', 'de': 'Drittland'}),
}
B2C_NOTE = ('Sales to consumers in other EU member states keep domestic VAT up to the EU-wide EUR 10,000 threshold '
            '(Article 59c of Directive 2006/112/EC); above it, charge the customer\'s country rate and declare it through OSS.')


# Statutory layouts of the annual accounts (tools/refdata/statements_<cc>.tsv), one per pack.
STATEMENT_SOURCES = {
    'be': 'Abbreviated model of the annual accounts (schéma abrégé / verkort schema) of the Royal Decree of 29 April 2019 '
          'implementing the Code of companies and associations, as published in the NBB/CBN filing models (codes 20/58, 10/49, 9900-9905)',
    'fr': 'PCG, règlement ANC n° 2014-03, articles 821-1 et suivants: modèles de bilan et de compte de résultat (en liste) du système de base, '
          'version consolidée au 1er janvier 2026 (règlement ANC n° 2022-06)',
    'lu': 'Abridged balance sheet (references 1101-1405 of the eCDF standard form) and abridged profit and loss account (items 1 to 18) '
          'of the Grand-ducal regulation of 12 September 2019 on the content and layout of the standard chart of accounts and '
          'the formats of the annual accounts (law of 19 December 2002, articles 34, 35 and 47)',
    'nl': 'Besluit modellen jaarrekening: model A (balance sheet) and model E (profit and loss account, categorical), '
          'abridged for small legal entities (articles 2:396 and 2:397 BW: gross margin)',
    'gb': 'Companies Act 2006 accounts formats: The Large and Medium-sized Companies and Groups (Accounts and Reports) '
          'Regulations 2008 (SI 2008/410) and The Small Companies and Groups (Accounts and Directors\' Report) Regulations '
          '2008 (SI 2008/409), Schedule 1 Part 1: balance sheet format 1 and profit and loss account format 1 '
          '(items without amounts in our chart are omitted, as Schedule 1 paragraph 5 allows)',
}
PL_TYPES = {'income', 'other_income', 'expense', 'other_expense', 'depreciation', 'cost_of_sales'}


def load_statements(code, lang_cols, accounts, defaults):
    """Read statements_<code>.tsv into pack report lines and check them against the chart of accounts.

    The loader assigns each account to one line per report, as accounting.report_account_map does in SQL: the line
    with the longest matching code prefix wins, a matching account type counts less than any prefix, ties go to the
    first line in display order. The checks: every balance-sheet account (and the bank, cash and suspense accounts the
    loader creates) lands on exactly one balance-sheet line and on no profit-and-loss line, every income or expense
    account on exactly one profit-and-loss line and on no balance-sheet line, totals have children, and one
    balance-sheet line receives the year's unallocated result (account type current_year_result)."""
    lines = []
    with open(os.path.join(REFDATA, f'statements_{code}.tsv'), encoding='utf-8') as f:
        for i, row in enumerate(csv.DictReader(f, delimiter='\t', quoting=csv.QUOTE_NONE), 1):
            lines.append({'report': row['report'], 'code': row['code'], 'name': row['en'], 'parent_code': row['parent'] or None,
                          'sequence': i * 10, 'account_code_prefixes': [x for x in row['prefixes'].split(',') if x],
                          'account_types': [x for x in row['types'].split(',') if x], 'sign': 1 if row['sign'] == '+' else -1,
                          'translations': {l: row[l] for l in lang_cols if row.get(l)}})
    errors = []
    by_key = {(l['report'], l['code']): l for l in lines}
    if len(by_key) != len(lines):
        errors.append('duplicate line codes')
    for l in lines:
        if l['report'] not in ('balance_sheet', 'profit_loss'):
            errors.append(f"{l['code']}: unknown report {l['report']}")
        if l['parent_code'] and (l['report'], l['parent_code']) not in by_key:
            errors.append(f"{l['code']}: parent {l['parent_code']} not found")
        if not (l['account_code_prefixes'] or l['account_types']) and not any(
                c['parent_code'] == l['code'] and c['report'] == l['report'] for c in lines):
            errors.append(f"{l['code']}: a total line needs children")
    if sum('current_year_result' in l['account_types'] for l in lines if l['report'] == 'balance_sheet') != 1:
        errors.append('exactly one balance-sheet line must take account type current_year_result (the unallocated result)')

    def best(report, acc):
        scored = []
        for l in lines:
            if l['report'] != report:
                continue
            score = max([100 + len(x) for x in l['account_code_prefixes'] if acc['code'].startswith(x)]
                        + [1 if acc['type'] in l['account_types'] else 0])
            if score:
                scored.append((-score, l['sequence'], l['code']))
        scored.sort()
        if len(scored) > 1 and scored[0][0] == scored[1][0] and scored[0][0] < -1:
            errors.append(f"{report} {acc['code']}: equally specific prefixes on lines {scored[0][2]} and {scored[1][2]}")
        return scored[0][2] if scored else None

    digits = 6
    generated = [{'code': defaults['suspense_account'], 'type': 'current_asset'},
                 {'code': defaults['bank_prefix'].ljust(digits - 1, '0') + '1', 'type': 'liquidity'},
                 {'code': defaults['cash_prefix'].ljust(digits - 1, '0') + '1', 'type': 'liquidity'}]
    codes = {a['code'] for a in accounts}
    for acc in accounts + [g for g in generated if g['code'] not in codes]:
        if acc['type'] == 'memorandum':
            continue
        bs, pl = best('balance_sheet', acc), best('profit_loss', acc)
        if acc['type'] in PL_TYPES:
            if not pl:
                errors.append(f"profit and loss: account {acc['code']} ({acc['type']}) is on no line")
            if bs:
                errors.append(f"balance sheet: income/expense account {acc['code']} is on line {bs}")
        else:
            if not bs and acc['type'] != 'current_year_result':
                errors.append(f"balance sheet: account {acc['code']} ({acc['type']}) is on no line")
            if pl:
                errors.append(f"profit and loss: balance-sheet account {acc['code']} is on line {pl}")
    if errors:
        sys.exit(f'statements_{code}.tsv:\n  ' + '\n  '.join(errors))
    return lines


def rate_key(r):
    return ('%g' % r).replace('.', '_')


class Pack:
    def __init__(self, code, lang_cols):
        self.code, self.taxes, self.regimes, self.tax_map = code, [], [], []
        self.accounts, self.lang_cols = [], lang_cols
        with open(os.path.join(REFDATA, f'coa_{code}.tsv'), encoding='utf-8') as f:
            for row in csv.DictReader(f, delimiter='\t', quoting=csv.QUOTE_NONE):
                self.accounts.append({'code': row['code'], 'name': row['en'], 'type': row['type'],
                                      'is_reconcilable': row['reconcile'] == '1' or row['type'] in ('receivable', 'payable'),
                                      'tags': [], 'translations': {l: row[l] for l in lang_cols if row.get(l)}})

    def tax(self, key, name, usage, amount, group, base, lines, scope=None, legal=None, seq=10, desc=None):
        """base = (invoice tags, refund tags); lines = [(factor, account, invoice tags, refund tags)]."""
        self.taxes.append({
            'key': key, 'name': name, 'label': name, 'description': desc, 'usage': usage,
            'computation': 'percent', 'amount': float(amount), 'group': group, 'scope': scope, 'tax_included': False,
            'affects_later_taxes': False, 'affected_by_earlier_taxes': True, 'tax_point': 'invoice', 'sequence': seq,
            'active': True, 'children': [], 'legal_notes': legal, 'translations': {},
            'base_tags': {'invoice': list(base[0]), 'refund': list(base[1])},
            'distribution': [d for f, acc, inv, ref in lines for d in (
                {'document_type': 'invoice', 'factor_percent': f, 'account': acc, 'tags': list(inv)},
                {'document_type': 'refund', 'factor_percent': f, 'account': acc, 'tags': list(ref)})]})
        return key

    def regime(self, key, country=None, group=None, vat=False, auto=True, seq=10, note=None, account_map=(), name=None, tr=None):
        n, t = REGIME_NAMES.get(key, (name, tr or {}))
        self.regimes.append({'key': key, 'name': name or n, 'applies_automatically': auto, 'requires_vat_number': vat,
                             'country': country, 'country_group': group, 'sequence': seq, 'note': note,
                             'translations': tr if tr is not None else t,
                             'account_map': [{'source': s, 'target': d} for s, d in account_map]})

    def map(self, regime, pairs):
        self.tax_map += [{'tax_regime': regime, 'source': s, 'target': t} for s, t in pairs]

    def eu_regimes(self, cc, sale_goods, sale_services, eu_goods, eu_services, export_goods, export_services,
                   purch_goods, purch_services, eu_acq_goods, eu_acq_services, import_goods, non_eu_services,
                   eu_account_map=(), export_account_map=()):
        """The four standard regimes of an EU member state and their tax maps.
        sale_goods / purch_goods etc. are lists of (domestic key, rate); the *_acq / non_eu maps go rate -> key."""
        self.regime('domestic', country=cc, seq=10)
        self.regime('eu_b2b', group='EU', vat=True, seq=20, account_map=eu_account_map)
        self.regime('eu_b2c', group='EU', seq=30, note=B2C_NOTE)
        self.regime('non_eu', seq=40, account_map=export_account_map)
        self.map('eu_b2b', [(k, eu_goods) for k, r in sale_goods] + [(k, eu_services) for k, r in sale_services]
                 + [(k, eu_acq_goods[r]) for k, r in purch_goods if r in eu_acq_goods]
                 + [(k, eu_acq_services[r]) for k, r in purch_services if r in eu_acq_services])
        self.map('non_eu', [(k, export_goods) for k, r in sale_goods] + [(k, export_services) for k, r in sale_services]
                 + [(k, import_goods) for k, r in purch_goods]
                 + [(k, non_eu_services[r]) for k, r in purch_services if r in non_eu_services])

    def dump(self, name, country, source, defaults, country_groups=None):
        return {'code': self.code, 'name': name, 'country': country, 'code_digits': 6, 'source': source,
                'country_groups': country_groups or {}, 'accounts': self.accounts, 'taxes': self.taxes,
                'tax_regimes': self.regimes, 'tax_map': self.tax_map, 'defaults': defaults, 'custom_fields': [],
                'report_lines_source': STATEMENT_SOURCES[self.code],
                'report_lines': load_statements(self.code, self.lang_cols, self.accounts, defaults)}


def pack_be():
    p = Pack('be', ['fr', 'nl', 'de'])
    OUT, IN = '451000', '411000'
    rates = {21: '03', 12: '02', 6: '01'}
    sale_g, sale_s, pur_g, pur_s = [], [], [], []
    acq_g, acq_s, rc_s = {}, {}, {}
    for r, grid in rates.items():
        sale_g.append((p.tax(f'vat_sale_{r}', f'{r}%', 'sale', r, f'VAT {r}%', ([grid], ['49']), [(100, OUT, ['54'], ['64'])], seq=10), r))
        sale_s.append((p.tax(f'vat_sale_{r}_services', f'{r}% S.', 'sale', r, f'VAT {r}%', ([grid], ['49']), [(100, OUT, ['54'], ['64'])],
                             scope='service', seq=11), r))
    p.tax('vat_sale_0', '0%', 'sale', 0, 'VAT 0%', (['00'], ['49']), [(100, OUT, [], [])], seq=12)
    p.tax('vat_sale_exempt', 'Exempt', 'sale', 0, 'VAT exempt', (['00'], ['49']), [(100, OUT, [], [])], seq=13,
          desc='Exempt supply under Article 44 of the Belgian VAT Code without right of deduction: grid 00 for a mixed or partial taxpayer (Intervat, frame II).')
    p.tax('vat_sale_0_cocontractant', '0% Cocontr.', 'sale', 0, 'VAT 0%', (['45'], ['49']), [(100, OUT, [], [])], seq=14,
          legal='Autoliquidation / Verlegging van heffing: VAT due by the customer (Article 51 §2, 5° of the Belgian VAT Code).')
    eu_g = p.tax('vat_sale_0_EU_goods', '0% EU G', 'sale', 0, 'VAT 0%', (['46'], ['48']), [(100, OUT, [], [])], scope='goods', legal=LEGAL['eu_goods'], seq=20)
    eu_s = p.tax('vat_sale_0_EU_services', '0% EU S', 'sale', 0, 'VAT 0%', (['44'], ['48']), [(100, OUT, [], [])], scope='service', legal=LEGAL['eu_services'], seq=21)
    ex_g = p.tax('vat_sale_0_export', '0% Export', 'sale', 0, 'VAT 0%', (['47'], ['49']), [(100, OUT, [], [])], scope='goods', legal=LEGAL['export'], seq=22)
    ex_s = p.tax('vat_sale_0_export_services', '0% Non-EU S', 'sale', 0, 'VAT 0%', (['47'], ['49']), [(100, OUT, [], [])], scope='service', legal=LEGAL['outside_services'], seq=23)
    for r in rates:
        pur_g.append((p.tax(f'vat_purchase_{r}_goods', f'{r}% G', 'purchase', r, f'VAT {r}%', (['81'], ['85']), [(100, IN, ['59'], ['63'])], scope='goods', seq=30), r))
        pur_s.append((p.tax(f'vat_purchase_{r}_services', f'{r}% S', 'purchase', r, f'VAT {r}%', (['82'], ['85']), [(100, IN, ['59'], ['63'])], scope='service', seq=31), r))
        pur_g.append((p.tax(f'vat_purchase_{r}_capital', f'{r}% Cap.', 'purchase', r, f'VAT {r}%', (['83'], ['85']), [(100, IN, ['59'], ['63'])], seq=32), r))
    p.tax('vat_purchase_0', '0%', 'purchase', 0, 'VAT 0%', (['82'], ['85']), [(100, IN, [], [])], seq=33)
    imp = p.tax('vat_purchase_0_import', '0% Import', 'purchase', 0, 'VAT 0%', ([], []), [(100, IN, [], [])], scope='goods', seq=34,
                desc='Supplier invoice for imported goods: the import VAT is paid at customs and booked on the customs document.')
    for r in rates:
        acq_g[r] = p.tax(f'vat_purchase_{r}_EU_goods', f'{r}% EU G', 'purchase', r, f'VAT {r}%', (['86'], ['84']),
                         [(100, IN, ['59'], ['63']), (-100, OUT, ['55'], ['64'])], scope='goods', seq=40)
        acq_s[r] = p.tax(f'vat_purchase_{r}_EU_services', f'{r}% EU S', 'purchase', r, f'VAT {r}%', (['88'], ['84']),
                         [(100, IN, ['59'], ['63']), (-100, OUT, ['55'], ['64'])], scope='service', seq=41)
        rc_s[r] = p.tax(f'vat_purchase_{r}_non_EU_services', f'{r}% Non-EU S', 'purchase', r, f'VAT {r}%', (['87'], ['85']),
                        [(100, IN, ['59'], ['63']), (-100, OUT, ['56'], ['64'])], scope='service', seq=42)
        p.tax(f'vat_purchase_{r}_cocontractant', f'{r}% Cocontr.', 'purchase', r, f'VAT {r}%', (['87'], ['85']),
              [(100, IN, ['59'], ['63']), (-100, OUT, ['56'], ['64'])], seq=43)
        p.tax(f'vat_purchase_{r}_import_deferred', f'{r}% Import ET14000', 'purchase', r, f'VAT {r}%', (['87'], ['85']),
              [(100, IN, ['59'], ['63']), (-100, OUT, ['57'], ['64'])], scope='goods', seq=44,
              desc='Import with deferred payment of VAT (ET 14.000 licence).')
    p.eu_regimes('BE', sale_g, sale_s, eu_g, eu_s, ex_g, ex_s, pur_g, pur_s, acq_g, acq_s, imp, rc_s)
    p.regime('cocontractant', name='Domestic reverse charge (contractor)', auto=False, seq=50,
             tr={'fr': 'Cocontractant', 'nl': 'Medecontractant', 'de': 'Vertragspartner'},
             note='Works on immovable property for a VAT-registered customer filing periodic returns: VAT due by the customer.')
    p.map('cocontractant', [(k, 'vat_sale_0_cocontractant') for k, _ in sale_g + sale_s]
          + [(k, f'vat_purchase_{r}_cocontractant') for k, r in pur_g + pur_s])
    return p.dump('Belgium (companies)', 'BE',
                  'PCMN annex 1 to the Royal Decree of 21 October 2018 (as amended 29 April 2019); SPF Finances VAT return grids; EU Directive 2006/112/EC',
                  {'receivable_account': '400000', 'payable_account': '440000', 'income_account': '700000', 'expense_account': '604000',
                   'exchange_gain_account': '754000', 'exchange_loss_account': '654000', 'suspense_account': '499000',
                   'stock_valuation_account': '340000', 'cash_difference_income_account': '743000',
                   'cash_difference_expense_account': '643000', 'bank_prefix': '550', 'cash_prefix': '570',
                   'sale_tax': 'vat_sale_21', 'purchase_tax': 'vat_purchase_21_goods',
                   'result_account': '140000', 'result_loss_account': '141000'},
                  {'EU': EU, 'SEPA': SEPA})


def pack_fr():
    p = Pack('fr', ['fr'])
    OUT, IN, IN_FA, DUE = '445710', '445660', '445620', '445200'
    rates = {20: '08', 10: '9B', 5.5: '09', 2.1: 'T6'}
    imp_line = {20: 'I1', 10: 'I2', 5.5: 'I4', 2.1: 'I5'}
    sale_g, sale_s, pur_g, pur_s = [], [], [], []
    acq_g, acq_s, rc_s = {}, {}, {}
    for r, ln in rates.items():
        k = rate_key(r)
        base = (['A1', f'{ln}_base'], ['A1', f'{ln}_base'])
        sale_g.append((p.tax(f'vat_sale_{k}', f'{r:g}%', 'sale', r, f'TVA {r:g}%', base, [(100, OUT, [f'{ln}_tax'], [f'{ln}_tax'])], seq=10), r))
        sale_s.append((p.tax(f'vat_sale_{k}_services', f'{r:g}% S.', 'sale', r, f'TVA {r:g}%', base, [(100, OUT, [f'{ln}_tax'], [f'{ln}_tax'])],
                             scope='service', seq=11), r))
    p.tax('vat_sale_exempt', 'Exonéré', 'sale', 0, 'TVA 0%', (['E2'], ['E2']), [(100, OUT, [], [])], seq=13,
          desc='Exempt or non-taxable domestic operation (line E2 of the CA3).')
    eu_g = p.tax('vat_sale_0_EU_goods', '0% UE B', 'sale', 0, 'TVA 0%', (['F2'], ['F2']), [(100, OUT, [], [])], scope='goods',
                 legal='Exonération de TVA, article 262 ter, I du CGI (livraison intracommunautaire).', seq=20)
    eu_s = p.tax('vat_sale_0_EU_services', '0% UE S', 'sale', 0, 'TVA 0%', (['E2'], ['E2']), [(100, OUT, [], [])], scope='service',
                 legal='Autoliquidation (article 283-2 du CGI, article 196 de la directive 2006/112/CE).', seq=21)
    ex_g = p.tax('vat_sale_0_export', '0% Export', 'sale', 0, 'TVA 0%', (['E1'], ['E1']), [(100, OUT, [], [])], scope='goods',
                 legal='Exonération de TVA, article 262 I du CGI (exportation).', seq=22)
    ex_s = p.tax('vat_sale_0_export_services', '0% Hors UE S', 'sale', 0, 'TVA 0%', (['E2'], ['E2']), [(100, OUT, [], [])], scope='service',
                 legal='TVA non applicable, article 259-1 du CGI.', seq=23)
    for r in rates:
        k = rate_key(r)
        pur_g.append((p.tax(f'vat_purchase_{k}_goods', f'{r:g}% B', 'purchase', r, f'TVA {r:g}%', ([], []), [(100, IN, ['20'], ['20'])], scope='goods', seq=30), r))
        pur_s.append((p.tax(f'vat_purchase_{k}_services', f'{r:g}% S', 'purchase', r, f'TVA {r:g}%', ([], []), [(100, IN, ['20'], ['20'])], scope='service', seq=31), r))
        pur_g.append((p.tax(f'vat_purchase_{k}_capital', f'{r:g}% Immo.', 'purchase', r, f'TVA {r:g}%', ([], []), [(100, IN_FA, ['19'], ['19'])], seq=32), r))
    p.tax('vat_purchase_0', '0%', 'purchase', 0, 'TVA 0%', ([], []), [(100, IN, [], [])], seq=33)
    imp = {}
    for r, ln in rates.items():
        k = rate_key(r)
        acq_g[r] = p.tax(f'vat_purchase_{k}_EU_goods', f'{r:g}% UE B', 'purchase', r, f'TVA {r:g}%', (['B2', f'{ln}_base'], ['B2', f'{ln}_base']),
                         [(100, IN, ['20'], ['20']), (-100, DUE, [f'{ln}_tax', '17'], [f'{ln}_tax', '17'])], scope='goods', seq=40)
        acq_s[r] = p.tax(f'vat_purchase_{k}_EU_services', f'{r:g}% UE S', 'purchase', r, f'TVA {r:g}%', (['A3', f'{ln}_base'], ['A3', f'{ln}_base']),
                         [(100, IN, ['20'], ['20']), (-100, DUE, [f'{ln}_tax'], [f'{ln}_tax'])], scope='service', seq=41)
        rc_s[r] = p.tax(f'vat_purchase_{k}_non_EU_services', f'{r:g}% Hors UE S', 'purchase', r, f'TVA {r:g}%', (['B4', f'{ln}_base'], ['B4', f'{ln}_base']),
                        [(100, IN, ['20'], ['20']), (-100, DUE, [f'{ln}_tax'], [f'{ln}_tax'])], scope='service', seq=42)
        il = imp_line[r]
        imp[r] = p.tax(f'vat_purchase_{k}_import', f'{r:g}% Import', 'purchase', r, f'TVA {r:g}%', (['A4', f'{il}_base'], ['A4', f'{il}_base']),
                       [(100, IN, ['20', '24'], ['20', '24']), (-100, DUE, [f'{il}_tax'], [f'{il}_tax'])], scope='goods', seq=43,
                       desc='Import VAT self-assessed on the return (autoliquidation, article 1695 II du CGI).')
    p.eu_regimes('FR', sale_g, sale_s, eu_g, eu_s, ex_g, ex_s, [], pur_s, acq_g, acq_s, None, rc_s)
    p.map('eu_b2b', [(k, acq_g[r]) for k, r in pur_g])
    p.map('non_eu', [(k, imp[r]) for k, r in pur_g])
    return p.dump('France (Plan comptable général)', 'FR',
                  'PCG, règlement ANC n° 2014-03 (version consolidée au 1er janvier 2026); impots.gouv.fr formulaire 3310-CA3-SD (2026)',
                  {'receivable_account': '411000', 'payable_account': '401000', 'income_account': '707000', 'expense_account': '607000',
                   'exchange_gain_account': '756000', 'exchange_loss_account': '656000', 'suspense_account': '471000',
                   'stock_valuation_account': '370000', 'cash_difference_income_account': '758000',
                   'cash_difference_expense_account': '658000', 'bank_prefix': '512', 'cash_prefix': '530',
                   'sale_tax': 'vat_sale_20', 'purchase_tax': 'vat_purchase_20_goods',
                   'result_account': '120000', 'result_loss_account': '129000'},
                  {'EU': EU, 'SEPA': SEPA})


def pack_lu():
    p = Pack('lu', ['fr'])
    OUT, IN = '461411', '421611'
    sale_box = {17: ('701', '702'), 14: ('703', '704'), 8: ('705', '706'), 3: ('031', '040')}
    acq_box = {17: ('711', '712'), 14: ('713', '714'), 8: ('715', '716'), 3: ('049', '054')}
    imp_box = {17: ('721', '722'), 14: ('723', '724'), 8: ('725', '726'), 3: ('059', '068')}
    eus_box = {17: ('741', '742'), 14: ('743', '744'), 8: ('745', '746'), 3: ('431', '432')}
    nes_box = {17: ('751', '752'), 14: ('753', '754'), 8: ('755', '756'), 3: ('441', '442')}
    sale_g, sale_s, pur_g, pur_s = [], [], [], []
    acq_g, acq_s, rc_s, imp = {}, {}, {}, {}
    for r, (b, t) in sale_box.items():
        sale_g.append((p.tax(f'vat_sale_{r}', f'{r}%', 'sale', r, f'TVA {r}%', (['012', b], ['012', b]), [(100, OUT, [t], [t])], seq=10), r))
        sale_s.append((p.tax(f'vat_sale_{r}_services', f'{r}% S.', 'sale', r, f'TVA {r}%', (['012', b], ['012', b]), [(100, OUT, [t], [t])],
                             scope='service', seq=11), r))
    p.tax('vat_sale_exempt', 'Exonéré', 'sale', 0, 'TVA 0%', (['012', '016'], ['012', '016']), [(100, OUT, [], [])], seq=13,
          desc='Exempt supply under Article 44 of the Luxembourg VAT law.')
    eu_g = p.tax('vat_sale_0_EU_goods', '0% UE B', 'sale', 0, 'TVA 0%', (['012', '457'], ['012', '457']), [(100, OUT, [], [])], scope='goods', legal=LEGAL['eu_goods'], seq=20)
    eu_s = p.tax('vat_sale_0_EU_services', '0% UE S', 'sale', 0, 'TVA 0%', (['012', '423'], ['012', '423']), [(100, OUT, [], [])], scope='service', legal=LEGAL['eu_services'], seq=21)
    ex_g = p.tax('vat_sale_0_export', '0% Export', 'sale', 0, 'TVA 0%', (['012', '014'], ['012', '014']), [(100, OUT, [], [])], scope='goods', legal=LEGAL['export'], seq=22)
    ex_s = p.tax('vat_sale_0_export_services', '0% Hors UE S', 'sale', 0, 'TVA 0%', (['012', '019'], ['012', '019']), [(100, OUT, [], [])], scope='service', legal=LEGAL['outside_services'], seq=23)
    for r in sale_box:
        pur_g.append((p.tax(f'vat_purchase_{r}_goods', f'{r}% B', 'purchase', r, f'TVA {r}%', ([], []), [(100, IN, ['458'], ['458'])], scope='goods', seq=30), r))
        pur_s.append((p.tax(f'vat_purchase_{r}_services', f'{r}% S', 'purchase', r, f'TVA {r}%', ([], []), [(100, IN, ['458'], ['458'])], scope='service', seq=31), r))
    p.tax('vat_purchase_0', '0%', 'purchase', 0, 'TVA 0%', ([], []), [(100, IN, [], [])], seq=33)
    for r in sale_box:
        b, t = acq_box[r]
        acq_g[r] = p.tax(f'vat_purchase_{r}_EU_goods', f'{r}% UE B', 'purchase', r, f'TVA {r}%', ([b], [b]),
                         [(100, IN, ['459'], ['459']), (-100, OUT, [t], [t])], scope='goods', seq=40)
        b, t = eus_box[r]
        acq_s[r] = p.tax(f'vat_purchase_{r}_EU_services', f'{r}% UE S', 'purchase', r, f'TVA {r}%', ([b], [b]),
                         [(100, IN, ['461'], ['461']), (-100, OUT, [t], [t])], scope='service', seq=41)
        b, t = nes_box[r]
        rc_s[r] = p.tax(f'vat_purchase_{r}_non_EU_services', f'{r}% Hors UE S', 'purchase', r, f'TVA {r}%', ([b], [b]),
                        [(100, IN, ['461'], ['461']), (-100, OUT, [t], [t])], scope='service', seq=42)
        b, t = imp_box[r]
        imp[r] = p.tax(f'vat_purchase_{r}_import', f'{r}% Import', 'purchase', r, f'TVA {r}%', ([b], [b]),
                       [(100, IN, ['460'], ['460']), (-100, OUT, [t], [t])], scope='goods', seq=43,
                       desc='Import VAT declared on the return (goods for business use).')
    p.tax('vat_purchase_17_domestic_rc', '17% Autoliq.', 'purchase', 17, 'TVA 17%', (['761'], ['761']),
          [(100, IN, ['461'], ['461']), (-100, OUT, ['762'], ['762'])], seq=44, desc='Domestic reverse charge (buyer liable for the VAT).')
    p.eu_regimes('LU', sale_g, sale_s, eu_g, eu_s, ex_g, ex_s, [], pur_s, acq_g, acq_s, None, rc_s)
    p.map('eu_b2b', [(k, acq_g[r]) for k, r in pur_g])
    p.map('non_eu', [(k, imp[r]) for k, r in pur_g])
    return p.dump('Luxembourg (Plan comptable normalisé)', 'LU',
                  'PCN 2020, Grand-ducal regulation of 12 September 2019 (Mémorial A 631); AED eCDF form TVA_DECM 2026',
                  {'receivable_account': '401100', 'payable_account': '441110', 'income_account': '706100', 'expense_account': '606100',
                   'exchange_gain_account': '756200', 'exchange_loss_account': '656200', 'suspense_account': '484000',
                   'stock_valuation_account': '361000', 'cash_difference_income_account': '748800',
                   'cash_difference_expense_account': '648800', 'bank_prefix': '513', 'cash_prefix': '516',
                   'sale_tax': 'vat_sale_17', 'purchase_tax': 'vat_purchase_17_goods',
                   'result_account': '142000'},
                  {'EU': EU, 'SEPA': SEPA})


def pack_nl():
    p = Pack('nl', ['nl'])
    OUT = {21: '150000', 9: '150100'}
    RC, IN = '150200', '150500'
    rates = {21: '1a', 9: '1b'}
    sale_g, sale_s, pur_g, pur_s = [], [], [], []
    acq_g, acq_s, rc_s, imp = {}, {}, {}, {}
    for r, rb in rates.items():
        lines = [(100, OUT[r], [f'{rb}_tax'], [f'{rb}_tax'])]
        sale_g.append((p.tax(f'vat_sale_{r}', f'{r}%', 'sale', r, f'BTW {r}%', ([f'{rb}_base'], [f'{rb}_base']), lines, seq=10), r))
        sale_s.append((p.tax(f'vat_sale_{r}_services', f'{r}% D.', 'sale', r, f'BTW {r}%', ([f'{rb}_base'], [f'{rb}_base']), lines, scope='service', seq=11), r))
    p.tax('vat_sale_0', '0%', 'sale', 0, 'BTW 0%', (['1e_base'], ['1e_base']), [(100, OUT[21], [], [])], seq=12)
    p.tax('vat_sale_exempt', 'Vrijgesteld', 'sale', 0, 'BTW 0%', ([], []), [(100, OUT[21], [], [])], seq=13,
          desc='Exempt supply (article 11 Wet OB 1968), not reported on the return.')
    p.tax('vat_sale_0_reverse_charge', '0% Verlegd', 'sale', 0, 'BTW 0%', (['1e_base'], ['1e_base']), [(100, OUT[21], [], [])], seq=14,
          legal='Btw verlegd: VAT reverse-charged to the customer (article 12 Wet OB 1968).')
    eu_g = p.tax('vat_sale_0_EU_goods', '0% EU G', 'sale', 0, 'BTW 0%', (['3b_base'], ['3b_base']), [(100, OUT[21], [], [])], scope='goods', legal=LEGAL['eu_goods'], seq=20)
    eu_s = p.tax('vat_sale_0_EU_services', '0% EU D', 'sale', 0, 'BTW 0%', (['3b_base'], ['3b_base']), [(100, OUT[21], [], [])], scope='service', legal=LEGAL['eu_services'], seq=21)
    ex_g = p.tax('vat_sale_0_export', '0% Export', 'sale', 0, 'BTW 0%', (['3a_base'], ['3a_base']), [(100, OUT[21], [], [])], scope='goods', legal=LEGAL['export'], seq=22)
    ex_s = p.tax('vat_sale_0_export_services', '0% Non-EU D', 'sale', 0, 'BTW 0%', ([], []), [(100, OUT[21], [], [])], scope='service', legal=LEGAL['outside_services'], seq=23)
    for r in rates:
        pur_g.append((p.tax(f'vat_purchase_{r}_goods', f'{r}% G', 'purchase', r, f'BTW {r}%', ([], []), [(100, IN, ['5b'], ['5b'])], scope='goods', seq=30), r))
        pur_s.append((p.tax(f'vat_purchase_{r}_services', f'{r}% D', 'purchase', r, f'BTW {r}%', ([], []), [(100, IN, ['5b'], ['5b'])], scope='service', seq=31), r))
    p.tax('vat_purchase_0', '0%', 'purchase', 0, 'BTW 0%', ([], []), [(100, IN, [], [])], seq=33)
    rc = lambda box: [(100, IN, ['5b'], ['5b']), (-100, RC, [f'{box}_tax'], [f'{box}_tax'])]
    for r in rates:
        acq_g[r] = p.tax(f'vat_purchase_{r}_EU_goods', f'{r}% EU G', 'purchase', r, f'BTW {r}%', (['4b_base'], ['4b_base']), rc('4b'), scope='goods', seq=40)
        acq_s[r] = p.tax(f'vat_purchase_{r}_EU_services', f'{r}% EU D', 'purchase', r, f'BTW {r}%', (['4b_base'], ['4b_base']), rc('4b'), scope='service', seq=41)
        rc_s[r] = p.tax(f'vat_purchase_{r}_non_EU_services', f'{r}% Non-EU D', 'purchase', r, f'BTW {r}%', (['4a_base'], ['4a_base']), rc('4a'), scope='service', seq=42)
        imp[r] = p.tax(f'vat_purchase_{r}_import', f'{r}% Import', 'purchase', r, f'BTW {r}%', (['4a_base'], ['4a_base']), rc('4a'), scope='goods', seq=43,
                       desc='Import with VAT reverse-charged on the return (article 23 licence).')
        p.tax(f'vat_purchase_{r}_domestic_rc', f'{r}% Verlegd', 'purchase', r, f'BTW {r}%', (['2a_base'], ['2a_base']), rc('2a'), seq=44,
              desc='Domestic supply with VAT reverse-charged to you (verleggingsregeling binnenland).')
    p.eu_regimes('NL', sale_g, sale_s, eu_g, eu_s, ex_g, ex_s, [], pur_s, acq_g, acq_s, None, rc_s,
                 eu_account_map=[('800000', '801000'), ('800100', '801100')],
                 export_account_map=[('800000', '802000'), ('800100', '802000')])
    p.map('eu_b2b', [(k, acq_g[r]) for k, r in pur_g])
    p.map('non_eu', [(k, imp[r]) for k, r in pur_g])
    return p.dump('Netherlands', 'NL',
                  'LeanERP chart of accounts (no statutory chart in NL); Belastingdienst aangifte omzetbelasting rubrieken 1a-5g',
                  {'receivable_account': '130000', 'payable_account': '140000', 'income_account': '800000', 'expense_account': '701000',
                   'exchange_gain_account': '900500', 'exchange_loss_account': '901500', 'suspense_account': '200000',
                   'stock_valuation_account': '330000', 'cash_difference_income_account': '840500',
                   'cash_difference_expense_account': '412500', 'bank_prefix': '110', 'cash_prefix': '100',
                   'sale_tax': 'vat_sale_21', 'purchase_tax': 'vat_purchase_21_goods',
                   'result_account': '004900'},
                  {'EU': EU, 'SEPA': SEPA})


def pack_gb():
    p = Pack('gb', [])
    OUT, IN = '220000', '220100'
    sale = [(p.tax('vat_sale_20', '20%', 'sale', 20, 'VAT 20%', (['box6'], ['box6']), [(100, OUT, ['box1'], ['box1'])], seq=10), 20),
            (p.tax('vat_sale_20_services', '20% S.', 'sale', 20, 'VAT 20%', (['box6'], ['box6']), [(100, OUT, ['box1'], ['box1'])], scope='service', seq=11), 20),
            (p.tax('vat_sale_5', '5%', 'sale', 5, 'VAT 5%', (['box6'], ['box6']), [(100, OUT, ['box1'], ['box1'])], seq=12), 5)]
    p.tax('vat_sale_20_professional', '20% Prof.', 'sale', 20, 'VAT 20%', (['box6'], ['box6']), [(100, OUT, ['box1'], ['box1'])], scope='service', seq=11,
          desc='Professional or other intangible services (consultancy, accountancy, legal, advertising, data processing, staff hire ...): '
               'outside the scope of UK VAT for any customer outside the UK (VATA 1994 Schedule 4A paragraph 16, VAT Notice 741A section 12).')
    p.tax('vat_sale_0', '0%', 'sale', 0, 'VAT 0%', (['box6'], ['box6']), [(100, OUT, [], [])], seq=13, desc='Zero-rated supply.')
    p.tax('vat_sale_exempt', 'Exempt', 'sale', 0, 'VAT exempt', (['box6'], ['box6']), [(100, OUT, [], [])], seq=14, desc='Exempt supply.')
    export = p.tax('vat_sale_0_export', '0% Export', 'sale', 0, 'VAT 0%', (['box6'], ['box6']), [(100, OUT, [], [])], scope='goods', seq=20,
                   legal='Zero-rated export of goods (VAT Notice 703).')
    outside = p.tax('vat_sale_outside_scope_services', 'Outside scope S', 'sale', 0, 'VAT 0%', (['box6'], ['box6']), [(100, OUT, [], [])], scope='service', seq=21,
                    legal='Outside the scope of UK VAT: place of supply is the customer\'s country (reverse charge may apply there).')
    purch = [(p.tax('vat_purchase_20', '20%', 'purchase', 20, 'VAT 20%', (['box7'], ['box7']), [(100, IN, ['box4'], ['box4'])], seq=30), 'g'),
             (p.tax('vat_purchase_20_services', '20% S', 'purchase', 20, 'VAT 20%', (['box7'], ['box7']), [(100, IN, ['box4'], ['box4'])], scope='service', seq=31), 's'),
             (p.tax('vat_purchase_5', '5%', 'purchase', 5, 'VAT 5%', (['box7'], ['box7']), [(100, IN, ['box4'], ['box4'])], seq=32), 'g')]
    p.tax('vat_purchase_0', '0%', 'purchase', 0, 'VAT 0%', (['box7'], ['box7']), [(100, IN, [], [])], seq=33)
    p.tax('vat_purchase_exempt', 'Exempt', 'purchase', 0, 'VAT exempt', (['box7'], ['box7']), [(100, IN, [], [])], seq=34)
    rc = p.tax('vat_purchase_20_reverse_charge_services', '20% RC S', 'purchase', 20, 'VAT 20%', (['box6', 'box7'], ['box6', 'box7']),
               [(100, IN, ['box4'], ['box4']), (-100, OUT, ['box1'], ['box1'])], scope='service', seq=40,
               desc='Services bought from abroad: reverse charge (VAT Notice 741A).')
    pva = p.tax('vat_purchase_20_import_pva', '20% Import PVA', 'purchase', 20, 'VAT 20%', (['box7'], ['box7']),
                [(100, IN, ['box4'], ['box4']), (-100, OUT, ['box1'], ['box1'])], scope='goods', seq=41,
                desc='Imported goods with postponed VAT accounting (Notice 702/1).')
    p.regime('domestic', group='UK_VAT', seq=10, tr={})
    p.regime('overseas', name='Overseas', seq=40, tr={}, account_map=[('400000', '400200')],
             note='Goods exported are zero-rated. Professional and other intangible services (tax "20% Prof.") are outside the scope of UK VAT '
                  'for any customer outside the UK; other services to consumers abroad keep UK VAT. Use "Overseas business" for B2B services.')
    p.regime('overseas_b2b', name='Overseas business', auto=False, seq=50, tr={}, account_map=[('400000', '400200')],
             note='Business customer outside the UK: services are outside the scope of UK VAT.')
    for reg in ('overseas', 'overseas_b2b'):
        p.map(reg, [(k, export) for k, r in sale if k != 'vat_sale_20_services']
              + [(k, rc if kind == 's' else pva) for k, kind in purch])
    p.map('overseas_b2b', [('vat_sale_20_services', outside)])
    for reg in ('overseas', 'overseas_b2b'):
        p.map(reg, [('vat_sale_20_professional', outside)])
    return p.dump('United Kingdom', 'GB', 'LeanERP chart of accounts (no statutory chart in the UK); HMRC VAT Return (VAT100) boxes 1-9',
                  {'receivable_account': '110000', 'payable_account': '210000', 'income_account': '400000', 'expense_account': '500000',
                   'exchange_gain_account': '402000', 'exchange_loss_account': '700200', 'suspense_account': '900000',
                   'stock_valuation_account': '100100', 'cash_difference_income_account': '402500',
                   'cash_difference_expense_account': '650500', 'bank_prefix': '1200', 'cash_prefix': '1210',
                   'sale_tax': 'vat_sale_20', 'purchase_tax': 'vat_purchase_20',
                   'result_account': '301000'},
                  {'UK_VAT': ['GB', 'IM', 'XI']})


PACKS = {'be': pack_be, 'fr': pack_fr, 'lu': pack_lu, 'nl': pack_nl, 'gb': pack_gb}


def build_pack(code):
    return PACKS[code]()


def main():
    if '--fetch' in sys.argv:
        fetch()
    n = build_sql()
    print('sql/90_reference_data.sql: %d currencies, %d countries, %d languages' % n)
    for code in PACKS:
        pack = build_pack(code)
        with open(os.path.join(ROOT, 'packs', f'{code}.json'), 'w', encoding='utf-8') as f:
            json.dump(pack, f, ensure_ascii=False, indent=1)
            f.write('\n')
        print(f"packs/{code}.json: {len(pack['accounts'])} accounts, {len(pack['taxes'])} taxes, "
              f"{len(pack['tax_regimes'])} tax regimes, {len(pack['tax_map'])} tax map lines, {len(pack['report_lines'])} statement lines")


if __name__ == '__main__':
    main()
