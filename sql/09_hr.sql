-- =====================================================================
-- SORlean · 09_hr — employees, contracts, skills, attendance, time off,
-- expenses, recruitment, fleet, lunch.
-- =====================================================================

create table hr.department (
  like core._base including all,
  company_id bigint references core.company default core.company_id(),
  name       text not null,
  parent_id  bigint references hr.department,
  manager_id bigint,
  color      smallint not null default 0,
  active     boolean not null default true
);
comment on table hr.department is 'Organisational unit; manager_id is the heading employee.';
comment on column hr.department.company_id is 'Company whose department it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column hr.department.name is 'Name of the department.';
comment on column hr.department.parent_id is 'Department this one is part of; NULL = top level.';
comment on column hr.department.manager_id is 'Employee heading the department.';
comment on column hr.department.color is 'Colour index of the department''s badge in the client; 0 = none.';
comment on column hr.department.active is 'false = archived, hidden from pickers.';

create table hr.job (
  like core._base including all,
  company_id bigint references core.company default core.company_id(),
  name       text not null,
  department_id bigint references hr.department,
  description text,
  requirements text,
  required_skills jsonb not null default '[]',
  openings   int not null default 0,
  is_recruiting boolean not null default false,
  is_published  boolean not null default false,
  owner_id   bigint references core.app_user,
  location_party_id bigint references core.party,
  contract_kind text,
  active     boolean not null default true
);
comment on table hr.job is 'Job position, and — when is_recruiting — an opening applicants can apply to. owner_id is the recruiter.';
comment on column hr.job.company_id is 'Company whose job position it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column hr.job.name is 'Title of the position.';
comment on column hr.job.department_id is 'Department the position belongs to.';
comment on column hr.job.description is 'Description of the role; shown on the website''s careers page when the opening is published.';
comment on column hr.job.requirements is 'Expected profile (experience, languages, licences); published with the description.';
comment on column hr.job.required_skills is 'Skills expected for the position, a JSON array (hr.skill ids); informative, not interpreted by the database.';
comment on column hr.job.openings is 'Positions still to fill; hr.applicant_hire takes one off.';
comment on column hr.job.is_recruiting is 'The position is open for applications.';
comment on column hr.job.is_published is 'The opening is listed on the company''s public careers page (web.jobs_list) while also recruiting and active.';
comment on column hr.job.owner_id is 'Recruiter in charge of the opening.';
comment on column hr.job.location_party_id is 'Site where the job is based: a party whose address is the workplace.';
comment on column hr.job.contract_kind is 'Type of contract offered (permanent, fixed_term ...), a free code shared with hr.contract.kind; published with the opening.';
comment on column hr.job.active is 'false = archived; archived positions are not published.';

create table hr.employee (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text not null,
  user_id    bigint references core.app_user,
  party_id bigint references core.party,
  resource_id bigint references core.resource,
  department_id bigint references hr.department,
  job_id     bigint references hr.job,
  job_title  text,
  manager_id bigint references hr.employee,
  coach_id   bigint references hr.employee,
  leave_approver_id   bigint references core.app_user,
  expense_approver_id bigint references core.app_user,
  work_email citext,
  work_phone text,
  work_location text,
  work_location_kind text check (work_location_kind in ('office','home','other')),
  calendar_id bigint references core.work_calendar,
  tz         text,
  kind       text not null default 'employee' check (kind in ('employee','worker','student','trainee','contractor','freelance')),
  badge_code text unique,
  pin        text,
  hourly_cost numeric not null default 0,
  departure_reason text,
  departed_on date,
  departure_note text,
  active     boolean not null default true
);
comment on table hr.employee is 'A person working for the company — the public, directory part. Private details are in hr.employee_private. | flags: audited';
comment on column hr.employee.hourly_cost is 'Internal cost per hour used to value timesheets.';
comment on column hr.employee.pin is 'Kiosk / POS PIN; never returned by the API.';
comment on column hr.employee.company_id is 'Company the person works for (default: the request''s company).';
comment on column hr.employee.name is 'Full name as shown in the directory.';
comment on column hr.employee.user_id is 'User account of the employee; links their own time off, expenses, attendances and lunch to them.';
comment on column hr.employee.party_id is 'Contact card of the person; taken from the user account or created by the database when the employee is created.';
comment on column hr.employee.resource_id is 'Schedulable resource of the person (core.resource, kind human) that carries their absences and planning; created by the database when the employee is created.';
comment on column hr.employee.department_id is 'Department the employee belongs to.';
comment on column hr.employee.job_id is 'Job position held.';
comment on column hr.employee.job_title is 'Title as displayed, which may differ from the job position''s name.';
comment on column hr.employee.manager_id is 'Direct manager: approves the employee''s time off, expenses and overtime and places them in the org chart.';
comment on column hr.employee.coach_id is 'Colleague mentoring the employee (onboarding, development); no approval rights.';
comment on column hr.employee.leave_approver_id is 'User who approves the employee''s time off, besides the manager and HR; NULL = the manager or HR only.';
comment on column hr.employee.expense_approver_id is 'User who approves the employee''s expenses, besides the manager and HR; NULL = the manager or HR only.';
comment on column hr.employee.work_email is 'Professional e-mail address; also identifies the employee in payroll imports.';
comment on column hr.employee.work_phone is 'Professional phone number.';
comment on column hr.employee.work_location is 'Usual place of work (site or office name).';
comment on column hr.employee.work_location_kind is '''office'' at a company site, ''home'' remote, ''other'' elsewhere (client site, on the road).';
comment on column hr.employee.calendar_id is 'Working schedule of the employee unless a running contract sets another; gives the days and hours of a time-off request and the overtime of a day. NULL = no schedule (calendar days are counted instead).';
comment on column hr.employee.tz is 'IANA time zone the employee works in (Europe/Brussels), for showing their times; NULL = not set.';
comment on column hr.employee.kind is 'Employment status: ''employee'' on payroll, ''worker'' blue-collar on payroll, ''student'' student job, ''trainee'' intern, ''contractor'' external under contract, ''freelance'' self-employed.';
comment on column hr.employee.badge_code is 'Code on the employee''s badge, unique; identifies them at the kiosk and in payroll imports.';
comment on column hr.employee.departure_reason is 'Why the employee left, a core.lookup code (scope hr.departure_reason); set by hr.employee_depart.';
comment on column hr.employee.departed_on is 'Last day of employment, set by hr.employee_depart; NULL while employed.';
comment on column hr.employee.departure_note is 'Free notes on the departure, set by hr.employee_depart.';
comment on column hr.employee.active is 'false = has left the company (archived); hr.employee_depart clears it once the departure date has passed.';
alter table hr.department add foreign key (manager_id) references hr.employee on delete set null;

create table hr.employee_private (
  employee_id bigint primary key references hr.employee on delete cascade,
  birthday   date,
  gender     text,
  marital_status text,
  nationality_id bigint references core.country,
  identification_no text,
  passport_no text,
  work_permit_number  text,
  permit_expires_on date,
  private_email citext,
  private_phone text,
  private_address jsonb,
  emergency_contact text,
  emergency_phone text,
  bank_account_id bigint references core.party_bank_account,
  children   int,
  education  text,
  km_home_work int,
  extra      jsonb not null default '{}'
);
comment on table hr.employee_private is 'Confidential personal data of an employee; readable only with hr admin level.';
comment on column hr.employee_private.employee_id is 'Employee the confidential data belongs to; one row per employee.';
comment on column hr.employee_private.birthday is 'Date of birth.';
comment on column hr.employee_private.gender is 'Gender as declared by the employee, free text.';
comment on column hr.employee_private.marital_status is 'Marital status (single, married, cohabiting ...), free text.';
comment on column hr.employee_private.nationality_id is 'Country of nationality.';
comment on column hr.employee_private.identification_no is 'National identification or social security number.';
comment on column hr.employee_private.passport_no is 'Passport number.';
comment on column hr.employee_private.work_permit_number is 'Work permit number of a foreign national; NULL when none is needed.';
comment on column hr.employee_private.permit_expires_on is 'Expiry date of the work permit.';
comment on column hr.employee_private.private_email is 'Personal e-mail address; filled from the applicant''s e-mail on hiring.';
comment on column hr.employee_private.private_phone is 'Personal phone number; filled from the applicant''s phone on hiring.';
comment on column hr.employee_private.private_address is 'Home address as a JSON object (street, zip, city, country ...).';
comment on column hr.employee_private.emergency_contact is 'Name of the person to contact in an emergency.';
comment on column hr.employee_private.emergency_phone is 'Phone number of the emergency contact.';
comment on column hr.employee_private.bank_account_id is 'Bank account of the employee''s party that salary and expense reimbursements are paid to.';
comment on column hr.employee_private.children is 'Number of dependent children.';
comment on column hr.employee_private.education is 'Highest education level or diploma, free text.';
comment on column hr.employee_private.km_home_work is 'Distance from home to the workplace in kilometres (commuting allowance).';

create table hr.contract (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  employee_id bigint not null references hr.employee on delete cascade,
  name       text not null,
  valid      daterange not null,
  trial_ends_on date,
  kind       text,
  wage       numeric not null default 0,
  wage_period text not null default 'month' check (wage_period in ('hour','day','month','year')),
  department_id bigint references hr.department,
  job_id     bigint references hr.job,
  calendar_id bigint references core.work_calendar,
  state      text not null default 'draft' check (state in ('draft','running','expired','cancelled')),
  exclude using gist (employee_id with =, valid with &&) where (state in ('draft','running'))
);
comment on table hr.contract is 'Employment terms of an employee over a period (one row per version: position, schedule and wage as of valid). Periods of active contracts cannot overlap.';
comment on column hr.contract.company_id is 'Company employing under this contract (default: the request''s company).';
comment on column hr.contract.employee_id is 'Employee the contract is with.';
comment on column hr.contract.name is 'Reference of this contract version, typically the employee and the start month.';
comment on column hr.contract.valid is 'Period the version covers; open-ended for a permanent contract. hr.employee_depart closes it on the departure date and a daily job expires a running contract once it has ended.';
comment on column hr.contract.trial_ends_on is 'Last day of the probation period; NULL when there is none.';
comment on column hr.contract.kind is 'Type of contract (permanent, fixed_term, interim ...), a free code also used for hr.job.contract_kind.';
comment on column hr.contract.wage is 'Gross wage per wage_period, in the company''s currency.';
comment on column hr.contract.wage_period is 'Period the wage is for: ''hour'', ''day'', ''month'' or ''year''.';
comment on column hr.contract.department_id is 'Department under this version; NULL = the employee''s department.';
comment on column hr.contract.job_id is 'Job position under this version; NULL = the employee''s job.';
comment on column hr.contract.calendar_id is 'Working schedule under this version; while the contract is running it overrides the employee''s calendar for time-off days and overtime. NULL = the employee''s calendar.';
comment on column hr.contract.state is '''draft'' being prepared, ''running'' in force, ''expired'' ended (by hr.employee_depart or the daily job once valid is past), ''cancelled'' never took effect. Draft and running contracts of an employee cannot overlap.';

create table hr.skill_type (
  like core._base including all,
  name   text not null unique,
  levels jsonb not null default '[{"name":"Beginner","progress":25},{"name":"Intermediate","progress":50},{"name":"Advanced","progress":75},{"name":"Expert","progress":100}]',
  is_certification boolean not null default false
);
comment on table hr.skill_type is 'Family of skills (Languages, Programming ...) with its proficiency scale.';
comment on column hr.skill_type.name is 'Name of the family (Languages, Software ...), unique.';
comment on column hr.skill_type.levels is 'Proficiency scale, a JSON array of {name, progress} with progress from 0 to 100 as stored in hr.person_skill.progress (default Beginner 25, Intermediate 50, Advanced 75, Expert 100).';
comment on column hr.skill_type.is_certification is 'Skills of this type are certifications held rather than graded abilities.';

create table hr.skill (
  like core._base including all,
  type_id bigint not null references hr.skill_type on delete cascade,
  name    text not null,
  unique (type_id, name)
);
comment on table hr.skill is 'A skill within a type.';
comment on column hr.skill.type_id is 'Skill type (family) the skill belongs to, which gives its proficiency scale.';
comment on column hr.skill.name is 'Name of the skill, unique within its type.';

create table hr.person_skill (
  like core._base including all,
  employee_id  bigint references hr.employee on delete cascade,
  applicant_id bigint,
  skill_id   bigint not null references hr.skill on delete cascade,
  progress   smallint not null check (progress between 0 and 100),
  valid      daterange not null default daterange(current_date, null),
  company_id bigint default core.company_id() references core.company,
  check (num_nonnulls(employee_id, applicant_id) = 1)
);
comment on column hr.person_skill.company_id is 'Company of the employee or applicant (server set).';
comment on table hr.person_skill is 'Proficiency of an employee or an applicant in a skill over a period (history kept by closing valid).';
comment on column hr.person_skill.employee_id is 'Employee who has the skill; NULL when the row is an applicant''s (exactly one of the two is set). Hiring moves an applicant''s skills to the new employee.';
comment on column hr.person_skill.applicant_id is 'Applicant who has the skill; NULL when the row is an employee''s. Cleared by hr.applicant_hire, which moves the skill to the new employee.';
comment on column hr.person_skill.skill_id is 'Skill assessed.';
comment on column hr.person_skill.progress is 'Proficiency from 0 to 100, read against the skill type''s levels (default 25 Beginner to 100 Expert).';
comment on column hr.person_skill.valid is 'Period the assessment holds (default: from today, open-ended); close it and add a row to record a new level while keeping the history.';

create table hr.resume_line (
  like core._base including all,
  employee_id bigint not null references hr.employee on delete cascade,
  kind       text not null default 'experience' check (kind in ('experience','education','certification','internal','training')),
  name       text not null,
  period     daterange,
  description text,
  course_id  bigint,
  company_id bigint not null default core.company_id() references core.company
);
comment on table hr.resume_line is 'Entry of an employee''s résumé.';
comment on column hr.resume_line.company_id is 'Company of the employee (server set).';
comment on column hr.resume_line.employee_id is 'Employee whose résumé it is.';
comment on column hr.resume_line.kind is '''experience'' past job, ''education'' studies, ''certification'' certificate obtained, ''internal'' position held in the company, ''training'' course followed.';
comment on column hr.resume_line.name is 'Title of the entry: job and employer, degree and school, course name.';
comment on column hr.resume_line.period is 'Dates the entry covers, open-ended when ongoing; NULL when unknown.';
comment on column hr.resume_line.description is 'Details of the entry (responsibilities, achievements, grade).';
comment on column hr.resume_line.course_id is 'E-learning course (web.course) the entry records; NULL for entries that are not a course.';

create table hr.attendance (
  like core._base including all,
  employee_id bigint not null references hr.employee on delete cascade,
  checked_in_at   timestamptz not null default now(),
  checked_out_at  timestamptz,
  worked_hours numeric generated always as (round(extract(epoch from checked_out_at - checked_in_at)::numeric / 3600, 2)) stored,
  overtime_hours numeric not null default 0,
  overtime_status text not null default 'to_approve' check (overtime_status in ('to_approve','approved','refused')),
  check_in_method    text not null default 'manual' check (check_in_method in ('kiosk','systray','manual','technical')),
  check_out_method   text check (check_out_method in ('kiosk','systray','manual','technical','auto')),
  location   jsonb,
  company_id bigint not null default core.company_id() references core.company,
  check (checked_out_at is null or checked_out_at >= checked_in_at)
);
comment on table hr.attendance is 'One presence period of an employee (check-in to check-out). Use hr.attendance_toggle to clock in/out.';
comment on column hr.attendance.company_id is 'Company of the employee (server set).';
comment on column hr.attendance.overtime_hours is 'Hours beyond the scheduled working time that day (server computed at check-out).';
comment on column hr.attendance.overtime_status is 'to_approve -> approved or refused, decided by the employee''s manager or an HR officer with hr.attendance_overtime_approve.';
comment on column hr.attendance.employee_id is 'Employee who clocked in.';
comment on column hr.attendance.checked_in_at is 'When the employee clocked in.';
comment on column hr.attendance.checked_out_at is 'When the employee clocked out; NULL while still in (an employee has at most one open attendance).';
comment on column hr.attendance.worked_hours is 'Hours between check-in and check-out, to two decimals; kept current by the database, NULL while still in.';
comment on column hr.attendance.check_in_method is 'How the check-in was recorded: ''kiosk'' the attendance kiosk, ''systray'' the desktop tray app, ''manual'' entered in the client, ''technical'' by an integration.';
comment on column hr.attendance.check_out_method is 'How the check-out was recorded: the same values as check_in_method, plus ''auto'' when closed automatically; NULL while still in.';
comment on column hr.attendance.location is 'Where the clocking happened as reported by the device (free-form JSON, such as coordinates or a kiosk name); NULL when not captured.';
create index on hr.attendance (employee_id, checked_in_at desc);
create unique index attendance_one_open on hr.attendance (employee_id) where checked_out_at is null;

create table hr.leave_type (
  like core._base including all,
  company_id bigint references core.company default core.company_id(),
  name       text not null,
  kind       text not null default 'paid' check (kind in ('paid','unpaid','sick','compensatory','other')),
  requires_allocation boolean not null default true,
  approval   text not null default 'manager' check (approval in ('none','manager','hr','both')),
  unit       text not null default 'day' check (unit in ('day','half_day','hour')),
  allows_negative boolean not null default false,
  max_negative numeric not null default 0,
  color      smallint not null default 0,
  sequence   int not null default 10,
  active     boolean not null default true
);
comment on table hr.leave_type is 'Kind of absence (paid time off, sick leave ...) and its approval rules.';
comment on column hr.leave_type.company_id is 'Company whose leave type it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column hr.leave_type.name is 'Name of the leave type (Paid time off, Sick leave ...).';
comment on column hr.leave_type.kind is 'Nature of the absence: ''paid'' paid leave, ''unpaid'' unpaid leave, ''sick'' sickness, ''compensatory'' recovery of overtime, ''other''.';
comment on column hr.leave_type.requires_allocation is 'A request needs an approved allocation with enough days left; false = not counted against a balance (sickness, unpaid leave).';
comment on column hr.leave_type.approval is '''none'' requests are approved on creation; ''manager'' and ''hr'' one approval by the manager, the designated approver or an HR officer; ''both'' double validation, two approvals in turn.';
comment on column hr.leave_type.unit is 'Granularity requests are taken in: ''day'', ''half_day'' or ''hour''. Balances are always in days.';
comment on column hr.leave_type.allows_negative is 'Requests may exceed the remaining balance, down to max_negative below zero.';
comment on column hr.leave_type.max_negative is 'Days the balance may go below zero when allows_negative.';
comment on column hr.leave_type.color is 'Colour index of the type in calendars; 0 = none.';
comment on column hr.leave_type.sequence is 'Display order among leave types, lowest first.';
comment on column hr.leave_type.active is 'false = archived; inactive types are left out of balances and pickers.';

create table hr.accrual_plan (
  like core._base including all,
  name     text not null,
  leave_type_id bigint references hr.leave_type,
  levels   jsonb not null default '[]',
  carryover text not null default 'all' check (carryover in ('none','all','capped')),
  carryover_cap numeric,
  active   boolean not null default true
);
comment on table hr.accrual_plan is 'Rule accruing time off periodically. levels = [{after_months, amount, unit(day|hour), frequency(daily|weekly|monthly|yearly), cap}].';
comment on column hr.accrual_plan.name is 'Name of the plan as HR officers know it.';
comment on column hr.accrual_plan.leave_type_id is 'Leave type the plan is meant to accrue; informative, as the allocation that follows the plan carries the type credited.';
comment on column hr.accrual_plan.levels is 'Tiers by seniority: JSON array of {after_months, amount, unit (day or hour, 8 hours = 1 day), frequency (daily, weekly, monthly, yearly), cap}. hr.accrue_leaves applies the highest tier reached since the employee''s first contract and never credits beyond cap.';
comment on column hr.accrual_plan.carryover is 'What happens to unused days at year end: ''none'' they lapse, ''all'' they are kept, ''capped'' they are kept up to carryover_cap. Informative: no job applies it yet.';
comment on column hr.accrual_plan.carryover_cap is 'Most days carried over to the next year when carryover is ''capped''; NULL otherwise.';
comment on column hr.accrual_plan.active is 'Only active plans are credited by the daily accrual job.';

create table hr.leave_allocation (
  like core._base including all,
  employee_id bigint not null references hr.employee on delete cascade,
  leave_type_id bigint not null references hr.leave_type,
  days       numeric not null check (days >= 0),
  valid      daterange not null default daterange(date_trunc('year', current_date)::date, null),
  state      text not null default 'draft' check (state in ('draft','approved','refused')),
  accrual_plan_id bigint references hr.accrual_plan,
  last_accrual_on date,
  note       text,
  company_id bigint not null default core.company_id() references core.company
);
comment on table hr.leave_allocation is 'Entitlement: days of a leave type granted to an employee for a period. An HR officer''s allocation for someone else is approved at once; any other is a request an HR officer approves (hr.leave_allocation_approve). An approved allocation is changed by HR officers only.';
comment on column hr.leave_allocation.state is '[action-only] draft -> approved (hr.leave_allocation_approve) or refused (hr.leave_allocation_refuse). Only approved allocations count in the balance.';
comment on column hr.leave_allocation.company_id is 'Company of the employee (server set).';
comment on column hr.leave_allocation.employee_id is 'Employee the days are granted to.';
comment on column hr.leave_allocation.leave_type_id is 'Leave type the days may be taken as.';
comment on column hr.leave_allocation.days is 'Days granted for the period, always in days whatever the type''s unit; increased by the daily accrual job when the allocation follows a plan.';
comment on column hr.leave_allocation.valid is 'Period in which the days may be taken (default: from 1 January this year, open-ended); hr.employee_depart closes it. Only allocations valid today count in the balance.';
comment on column hr.leave_allocation.accrual_plan_id is 'Accrual plan crediting days to the allocation over time; NULL = a fixed grant.';
comment on column hr.leave_allocation.last_accrual_on is 'Date the accrual job last credited the allocation; set by hr.accrue_leaves.';
comment on column hr.leave_allocation.note is 'Free notes (why the days are granted).';

create table hr.leave (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  employee_id bigint not null references hr.employee on delete cascade,
  leave_type_id bigint not null references hr.leave_type,
  period     tstzrange not null,
  days       numeric not null default 0,
  hours      numeric not null default 0,
  state      text not null default 'requested' check (state in ('requested','approved_once','approved','refused','cancelled')),
  reason     text,
  approved_by bigint references core.app_user,
  second_approved_by bigint references core.app_user,
  time_off_id bigint references core.time_off on delete set null,
  exclude using gist (employee_id with =, period with &&) where (state in ('requested','approved_once','approved'))
);
comment on table hr.leave is 'Time-off request of an employee. days/hours are computed from the employee''s working schedule. Overlapping active requests are rejected.';
comment on column hr.leave.state is '[action-only] requested -> (approved_once ->) approved, or refused / cancelled. Use hr.leave_approve / leave_refuse / leave_cancel.';
comment on column hr.leave.days is 'Working days in the period per the employee schedule (server computed).';
comment on column hr.leave.hours is 'Working hours in the period (server computed).';
comment on column hr.leave.approved_by is '[action-only] Who gave the (first) approval (hr.leave_approve).';
comment on column hr.leave.second_approved_by is '[action-only] Who gave the second approval of a double-validation type (hr.leave_approve).';
comment on column hr.leave.company_id is 'Company of the employee; filled in by a trigger.';
comment on column hr.leave.employee_id is 'Employee requesting the time off.';
comment on column hr.leave.leave_type_id is 'Kind of absence requested; sets the allocation, approval and balance rules.';
comment on column hr.leave.period is 'Start and end of the absence; days and hours are computed from the working schedule over it. Active requests of an employee cannot overlap.';
comment on column hr.leave.reason is 'Reason given by the employee, or the refusal reason set by hr.leave_refuse.';
comment on column hr.leave.time_off_id is 'Absence written to the employee''s calendar (core.time_off) on final approval; removed on refusal or cancellation.';

create table hr.expense (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  employee_id bigint not null references hr.employee,
  name       text not null,
  date       date not null default current_date,
  variant_id bigint references catalog.variant,
  quantity   numeric not null default 1,
  total      numeric not null check (total >= 0),
  currency_id bigint not null references core.currency,
  tax_ids    bigint[] not null default '{}',
  paid_by    text not null default 'employee' check (paid_by in ('employee','company')),
  state      text not null default 'draft' check (state in ('draft','submitted','approved','posted','paid','refused')),
  approved_by bigint references core.app_user,
  refuse_reason text,
  account_id bigint references accounting.account,
  journal_entry_id bigint references accounting.journal_entry,
  analytic_distribution jsonb,
  reinvoice_sales_order_id bigint references sales.sales_order,
  note       text
);
comment on table hr.expense is 'Expense claim of an employee (total is tax-included). Receipts are core.attachment rows on the expense. Approved expenses are posted to accounting and reimbursed. | flags: audited';
comment on column hr.expense.state is '[action-only] draft -> submitted -> approved -> posted -> paid, or refused. Use hr.expense_submit / expense_approve / expense_refuse / expense_post.';
comment on column hr.expense.approved_by is '[action-only] Who approved the expense (hr.expense_approve).';
comment on column hr.expense.journal_entry_id is '[action-only] The bill the expense was posted as (hr.expense_post).';
comment on column hr.expense.company_id is 'Company that bears the expense (default: the request''s company).';
comment on column hr.expense.employee_id is 'Employee claiming the expense.';
comment on column hr.expense.name is 'What was bought, as shown on the claim and on the bill it is posted as.';
comment on column hr.expense.date is 'Date of the expense; the date of the bill when posted.';
comment on column hr.expense.variant_id is 'Expense product bought (a variant that can be expensed); gives the default expense account. NULL for a free-form expense.';
comment on column hr.expense.quantity is 'Quantity bought, for information; total is the amount claimed and the bill has one line.';
comment on column hr.expense.total is 'Amount claimed, tax included, in the expense''s currency; the posted bill backs the taxes out of it.';
comment on column hr.expense.currency_id is 'Currency the expense was paid in.';
comment on column hr.expense.tax_ids is 'Taxes included in the total (accounting.tax ids), backed out when posting.';
comment on column hr.expense.paid_by is '''employee'' paid out of pocket, to be reimbursed; ''company'' paid with a company card or account.';
comment on column hr.expense.refuse_reason is 'Why the expense was refused, set by hr.expense_refuse; the employee corrects it and submits again.';
comment on column hr.expense.account_id is 'Expense account to book on; NULL = the product''s expense account, else the company''s expense_account_id setting.';
comment on column hr.expense.analytic_distribution is 'Share per analytic account: {"<analytic_account_id>": percent}; copied to the bill line when posted.';
comment on column hr.expense.reinvoice_sales_order_id is 'Sales order the expense is to be re-invoiced to the customer on; NULL = not re-invoiced.';
comment on column hr.expense.note is 'Free notes for the approver.';

create table hr.applicant (
  like core._base including all,
  company_id bigint references core.company default core.company_id(),
  job_id     bigint references hr.job,
  name       text not null,
  email      citext,
  phone      text,
  linkedin   text,
  party_id bigint references core.party,
  stage_id   bigint references core.stage,
  owner_id   bigint references core.app_user,
  interviewer_ids bigint[] not null default '{}',
  department_id bigint references hr.department,
  priority   smallint not null default 0 check (priority between 0 and 3),
  salary_expected numeric,
  salary_proposed numeric,
  available_on date,
  degree     text,
  source     text,
  medium     text,
  campaign_id bigint references marketing.campaign,
  status     text not null default 'open' check (status in ('open','hired','refused')),
  refuse_reason text,
  in_talent_pool boolean not null default false,
  employee_id bigint references hr.employee,
  summary    text,
  active     boolean not null default true
);
comment on table hr.applicant is 'Candidate for a job opening. Stages are core.stage rows with scope hr.applicant; the CV is an attachment.';
comment on column hr.applicant.company_id is 'Company whose applicant it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column hr.applicant.interviewer_ids is 'Users who interview the applicant. [references core.app_user]';
comment on column hr.applicant.status is '[action-only] open -> hired (hr.applicant_hire) or refused (hr.applicant_refuse).';
comment on column hr.applicant.job_id is 'Job opening applied to; NULL for a spontaneous application.';
comment on column hr.applicant.name is 'Full name of the candidate.';
comment on column hr.applicant.email is 'E-mail address of the candidate; becomes the private e-mail of the employee on hiring.';
comment on column hr.applicant.phone is 'Phone number of the candidate; becomes the private phone of the employee on hiring.';
comment on column hr.applicant.linkedin is 'URL of the candidate''s LinkedIn profile.';
comment on column hr.applicant.party_id is 'Contact card of the candidate when they already exist as a party; reused as the employee''s party on hiring.';
comment on column hr.applicant.stage_id is 'Recruitment pipeline stage (core.stage, scope hr.applicant); hr.applicant_hire moves the applicant to the won stage.';
comment on column hr.applicant.owner_id is 'Recruiter in charge of the applicant.';
comment on column hr.applicant.department_id is 'Department the candidate would join (default: the job''s); becomes the employee''s department on hiring.';
comment on column hr.applicant.priority is 'Rating of the candidate from 0 (not rated) to 3 (excellent), shown as stars.';
comment on column hr.applicant.salary_expected is 'Salary the candidate asks for, in the company''s currency per month (the default wage period of contracts).';
comment on column hr.applicant.salary_proposed is 'Salary offered to the candidate, in the company''s currency per month; becomes the wage of the draft contract hr.applicant_hire creates unless another is given.';
comment on column hr.applicant.available_on is 'Date from which the candidate can start.';
comment on column hr.applicant.degree is 'Highest degree of the candidate, a core.lookup code (scope hr.degree).';
comment on column hr.applicant.source is 'Where the candidate came from (website, referral, job board ...), a core.lookup code (scope marketing.source).';
comment on column hr.applicant.medium is 'Channel the source reached them through (organic, social, event ...), a core.lookup code (scope marketing.medium).';
comment on column hr.applicant.campaign_id is 'Recruitment campaign the application is attributed to.';
comment on column hr.applicant.refuse_reason is 'Why the candidate was refused, a core.lookup code (scope hr.refuse_reason); set by hr.applicant_refuse.';
comment on column hr.applicant.in_talent_pool is 'Keep the candidate on file for future openings, even when refused for this one.';
comment on column hr.applicant.employee_id is 'Employee created from the candidate by hr.applicant_hire; NULL until hired.';
comment on column hr.applicant.summary is 'Recruiter''s notes on the candidate: profile, interviews, impressions.';
comment on column hr.applicant.active is 'false = archived; hr.applicant_refuse archives the applicant it refuses.';
alter table hr.person_skill add foreign key (applicant_id) references hr.applicant on delete cascade;

create table hr.vehicle (
  like core._base including all,
  company_id bigint references core.company default core.company_id(),
  name       text not null,
  license_plate text unique,
  vin        text,
  brand      text,
  model      text,
  model_year int,
  category   text,
  driver_id  bigint references core.party,
  owner_id   bigint references core.app_user,
  state      text,
  acquired_on date,
  odometer   numeric not null default 0,
  odometer_unit text not null default 'km' check (odometer_unit in ('km','mi')),
  fuel_type  text,
  transmission text,
  co2        numeric,
  horsepower int,
  seats      int,
  catalog_value numeric,
  residual_value numeric,
  active     boolean not null default true
);
comment on table hr.vehicle is 'Company vehicle. state is a core.lookup code (scope hr.vehicle_state).';
comment on column hr.vehicle.company_id is 'Company whose vehicle it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column hr.vehicle.name is 'Name of the vehicle as shown in the fleet (model and use).';
comment on column hr.vehicle.license_plate is 'Registration plate, unique.';
comment on column hr.vehicle.vin is 'Vehicle identification (chassis) number.';
comment on column hr.vehicle.brand is 'Make (Ford, Renault ...).';
comment on column hr.vehicle.model is 'Model and version.';
comment on column hr.vehicle.model_year is 'Model year of the vehicle.';
comment on column hr.vehicle.category is 'Kind of vehicle (car, van, truck, bike ...), free text.';
comment on column hr.vehicle.driver_id is 'Current driver, a party (usually an employee''s); changes of driver are logged in hr.vehicle_log.';
comment on column hr.vehicle.owner_id is 'Fleet manager responsible for the vehicle.';
comment on column hr.vehicle.state is 'Fleet status, a core.lookup code (scope hr.vehicle_state: new request, registered, downgraded ...).';
comment on column hr.vehicle.acquired_on is 'Date the vehicle entered the fleet.';
comment on column hr.vehicle.odometer is 'Latest mileage reading, in odometer_unit, entered by hand; readings are kept in hr.vehicle_log.';
comment on column hr.vehicle.odometer_unit is 'Unit of the mileage: ''km'' kilometres or ''mi'' miles.';
comment on column hr.vehicle.fuel_type is 'Fuel or energy (diesel, petrol, electric, hybrid ...), free text.';
comment on column hr.vehicle.transmission is 'Gearbox (manual, automatic), free text.';
comment on column hr.vehicle.co2 is 'CO2 emissions in g/km, for taxation and reporting.';
comment on column hr.vehicle.horsepower is 'Engine power in horsepower.';
comment on column hr.vehicle.seats is 'Number of seats.';
comment on column hr.vehicle.catalog_value is 'List price when new, in the company''s currency (basis for benefit-in-kind taxation).';
comment on column hr.vehicle.residual_value is 'Expected value at the end of the lease or of its use, in the company''s currency.';
comment on column hr.vehicle.active is 'false = has left the fleet (archived).';

create table hr.vehicle_log (
  like core._base including all,
  vehicle_id bigint not null references hr.vehicle on delete cascade,
  kind       text not null check (kind in ('odometer','service','contract','assignment')),
  date       date not null default current_date,
  period     daterange,
  odometer   numeric,
  service_type text,
  name       text,
  amount     numeric,
  recurring_amount numeric,
  recurring_frequency text check (recurring_frequency in ('daily','weekly','monthly','yearly')),
  vendor_id  bigint references core.party,
  driver_id  bigint references core.party,
  state      text not null default 'done' check (state in ('new','running','done','expired','cancelled')),
  note       text
);
comment on table hr.vehicle_log is 'Everything that happens to a vehicle: odometer readings, services/repairs, contracts (lease, insurance) and driver assignments.';
comment on column hr.vehicle_log.vehicle_id is 'Vehicle the entry is about.';
comment on column hr.vehicle_log.kind is '''odometer'' mileage reading, ''service'' maintenance or repair, ''contract'' lease, insurance or other recurring contract, ''assignment'' change of driver.';
comment on column hr.vehicle_log.date is 'Date of the reading, service or assignment; start date of a contract.';
comment on column hr.vehicle_log.period is 'Term of a contract (kind contract); NULL for other entries.';
comment on column hr.vehicle_log.odometer is 'Mileage read, in the vehicle''s odometer_unit (a reading, or the mileage at a service).';
comment on column hr.vehicle_log.service_type is 'Nature of a service, a core.lookup code (scope hr.service_type: maintenance, tyres ...).';
comment on column hr.vehicle_log.name is 'Short description of the entry: what was done, the contract, the reading.';
comment on column hr.vehicle_log.amount is 'One-off cost of the service or contract, in the company''s currency.';
comment on column hr.vehicle_log.recurring_amount is 'Instalment of a contract, in the company''s currency, due every recurring_frequency.';
comment on column hr.vehicle_log.recurring_frequency is 'How often the instalment is due: ''daily'', ''weekly'', ''monthly'' or ''yearly''.';
comment on column hr.vehicle_log.vendor_id is 'Garage, lessor or insurer the service or contract is with.';
comment on column hr.vehicle_log.driver_id is 'Driver assigned (kind assignment).';
comment on column hr.vehicle_log.state is '''new'' planned, ''running'' contract in force or service under way, ''done'' completed (the default), ''expired'' contract ended, ''cancelled''.';
comment on column hr.vehicle_log.note is 'Free notes.';
alter table inventory.batch add foreign key (vehicle_id) references hr.vehicle;

create table hr.lunch_supplier (
  like core._base including all,
  company_id bigint references core.company default core.company_id(),
  party_id bigint not null references core.party,
  name       text not null,
  weekdays   smallint[] not null default '{1,2,3,4,5}',
  order_deadline time,
  delivery   text not null default 'delivery' check (delivery in ('delivery','pickup')),
  send_by    text not null default 'phone' check (send_by in ('phone','email')),
  toppings   jsonb not null default '[]',
  active     boolean not null default true
);
comment on table hr.lunch_supplier is 'Lunch vendor with ordering days, cut-off time and optional extras (toppings).';
comment on column hr.lunch_supplier.company_id is 'Company whose lunch vendor it is (default: the request''s company); NULL = shared by every company, kept by platform administrators.';
comment on column hr.lunch_supplier.party_id is 'Contact card of the vendor (address, phone and e-mail the orders go to).';
comment on column hr.lunch_supplier.name is 'Name of the vendor as shown when ordering.';
comment on column hr.lunch_supplier.weekdays is 'ISO weekdays the vendor takes orders for, 1 = Monday to 7 = Sunday (default Monday to Friday).';
comment on column hr.lunch_supplier.order_deadline is 'Time of day after which orders for the day are no longer taken; NULL = no cut-off.';
comment on column hr.lunch_supplier.delivery is '''delivery'' the vendor delivers to the office, ''pickup'' someone collects the order.';
comment on column hr.lunch_supplier.send_by is 'How the day''s orders are passed to the vendor: ''phone'' or ''email''.';
comment on column hr.lunch_supplier.toppings is 'Extras users may add to the vendor''s dishes, a JSON array of items (name and price); the chosen ones are copied to the order.';
comment on column hr.lunch_supplier.active is 'false = no longer ordered from.';

create table hr.lunch_product (
  like core._base including all,
  supplier_id bigint not null references hr.lunch_supplier on delete cascade,
  name     text not null,
  category text,
  price    numeric not null default 0,
  description text,
  active   boolean not null default true
);
comment on table hr.lunch_product is 'Dish offered by a lunch supplier.';
comment on column hr.lunch_product.supplier_id is 'Supplier offering the dish.';
comment on column hr.lunch_product.name is 'Name of the dish.';
comment on column hr.lunch_product.category is 'Menu section (sandwich, salad, drink ...), free text.';
comment on column hr.lunch_product.price is 'Price of one portion, in the company''s currency.';
comment on column hr.lunch_product.description is 'Ingredients or description shown when ordering.';
comment on column hr.lunch_product.active is 'false = no longer on the menu.';

create table hr.lunch_order (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  user_id    bigint not null default core.uid() references core.app_user,
  product_id bigint not null references hr.lunch_product,
  date       date not null default current_date,
  quantity   numeric not null default 1,
  toppings   jsonb not null default '[]',
  price      numeric not null default 0,
  state      text not null default 'new' check (state in ('new','ordered','sent','confirmed','cancelled')),
  note       text
);
comment on table hr.lunch_order is 'A user''s lunch order for a day. Balance = top-ups minus confirmed orders (view hr.lunch_balance).';
comment on column hr.lunch_order.company_id is 'Company of the order (default: the request''s company).';
comment on column hr.lunch_order.user_id is 'User who ordered (default: the current user); their lunch wallet is charged.';
comment on column hr.lunch_order.product_id is 'Dish ordered.';
comment on column hr.lunch_order.date is 'Day the lunch is for.';
comment on column hr.lunch_order.quantity is 'Number of portions.';
comment on column hr.lunch_order.toppings is 'Extras chosen among the supplier''s toppings, a JSON array copied from hr.lunch_supplier.toppings.';
comment on column hr.lunch_order.price is 'Total to pay for the order (dish and extras, for the quantity), in the company''s currency; debited from the wallet while ordered, sent or confirmed.';
comment on column hr.lunch_order.state is '''new'' in the basket, ''ordered'' placed by the user, ''sent'' passed on to the supplier, ''confirmed'' received, ''cancelled''. Ordered, sent and confirmed orders count against the wallet.';
comment on column hr.lunch_order.note is 'Instructions for the supplier (no onions ...).';

create table hr.lunch_topup (
  like core._base including all,
  user_id  bigint not null references core.app_user,
  date     date not null default current_date,
  amount   numeric not null,
  description text
);
comment on table hr.lunch_topup is 'Money added to (or removed from) a user''s lunch wallet.';
comment on column hr.lunch_topup.user_id is 'User whose lunch wallet is credited.';
comment on column hr.lunch_topup.date is 'Day of the top-up.';
comment on column hr.lunch_topup.amount is 'Amount added to the wallet, in the company''s currency; negative to take money back.';
comment on column hr.lunch_topup.description is 'What the top-up is (cash received, payroll deduction, correction ...).';

create view hr.lunch_balance with (security_invoker = true) as
  select u.id as user_id,
         coalesce((select sum(amount) from hr.lunch_topup t where t.user_id = u.id), 0)
       - coalesce((select sum(price) from hr.lunch_order o where o.user_id = u.id and o.state in ('ordered','sent','confirmed')), 0) as balance
    from core.app_user u;
comment on view hr.lunch_balance is 'Lunch wallet balance per user.';

-- =====================================================================
create function hr.employee_before() returns trigger language plpgsql as $$
begin
  if new.resource_id is null then
    insert into core.resource (name, kind, calendar_id, user_id, company_id) values (new.name, 'human', new.calendar_id, new.user_id, new.company_id)
    returning id into new.resource_id;
  end if;
  if new.party_id is null and new.user_id is not null then
    select party_id into new.party_id from core.app_user where id = new.user_id;
  end if;
  if new.party_id is null then
    insert into core.party (name, kind, email, phone, is_employee, company_id) values (new.name, 'person', new.work_email, new.work_phone, true, new.company_id)
    returning id into new.party_id;
  end if;
  return new;
end $$;
create trigger employee_before before insert on hr.employee for each row execute function hr.employee_before();

create function hr.employee_created() returns trigger language plpgsql as $$
begin
  -- onboarding workflows start here
  perform core.emit('hr.employee.created', 'hr.employee', new.id, jsonb_build_object('name', new.name, 'user_id', new.user_id, 'manager_id', new.manager_id, 'department_id', new.department_id), new.company_id);
  return null;
end $$;
create trigger employee_created after insert on hr.employee for each row execute function hr.employee_created();

create function hr.employee_calendar(p_employee_id bigint, p_on date default current_date) returns bigint language sql stable as $$
  select coalesce((select c.calendar_id from hr.contract c where c.employee_id = e.id and c.state = 'running' and c.valid @> p_on limit 1), e.calendar_id)
    from hr.employee e where e.id = p_employee_id
$$;

create function hr.my_employee_id() returns bigint language sql stable as
$$ select id from hr.employee where user_id = core.uid() and active order by id limit 1 $$;
comment on function hr.my_employee_id() is 'Employee record of the current user.';

-- an employee's attendances and résumé belong to the employee's company
create function hr.employee_company() returns trigger language plpgsql as $$
begin
  new.company_id := (select company_id from hr.employee where id = new.employee_id);
  return new;
end $$;
create trigger employee_company before insert or update of employee_id, company_id on hr.attendance for each row execute function hr.employee_company();
create trigger employee_company before insert or update of employee_id, company_id on hr.resume_line for each row execute function hr.employee_company();

create function hr.person_skill_company() returns trigger language plpgsql as $$
begin
  new.company_id := coalesce((select company_id from hr.employee where id = new.employee_id), (select company_id from hr.applicant where id = new.applicant_id), new.company_id);
  return new;
end $$;
create trigger person_skill_company before insert or update of employee_id, applicant_id, company_id on hr.person_skill for each row execute function hr.person_skill_company();

-- who decides on an employee's time off or expense: their manager or designated approver, else an HR officer who may
-- change that row; never the employee themself
create function hr.require_approver(p_kind text, p_id bigint, p_employee_id bigint, p_company_id bigint) returns void language plpgsql stable as $$
declare e hr.employee;
begin
  select * into e from hr.employee where id = p_employee_id;
  if core.uid() is not null and e.user_id = core.uid() then
    perform core.fail(p_kind || '_self_approval', format('you cannot decide on your own %s', case p_kind when 'leave' then 'time off' else p_kind end),
                      'Your manager, your designated approver or HR decides on it.');
  end if;
  if core.is_maintenance() or core.is_trusted() then return; end if;
  if not (p_company_id = any(core.company_ids())) then
    perform core.fail('not_found', format('hr.%s %s not found or not accessible', p_kind, p_id));
  end if;
  if core.uid() is not null and core.uid() in (case p_kind when 'leave' then e.leave_approver_id when 'expense' then e.expense_approver_id end,
                                               (select user_id from hr.employee where id = e.manager_id)) then
    return;
  end if;
  perform core.require('hr', 'admin');
  perform core.require_row('hr.' || p_kind, p_id, 'write');
end $$;
comment on function hr.require_approver(text, bigint, bigint, bigint) is 'Raises unless the current user may approve or refuse an employee''s leave, expense or attendance overtime (p_kind): the employee''s manager or designated approver, or an HR officer (hr admin) with write access to the row. Nobody decides on their own request.';

create domain hr.check_in_method as text check (value in ('kiosk', 'systray', 'manual', 'technical'));
comment on domain hr.check_in_method is 'How an attendance was clocked.';

create function hr.attendance_toggle(p_employee_id bigint default null, p_mode hr.check_in_method default 'manual') returns bigint
language plpgsql set app.action = 'on' as $$
declare v_emp bigint := coalesce(p_employee_id, hr.my_employee_id()); a hr.attendance; v_sched numeric; v_cal bigint; v_day numeric;
begin
  if v_emp is null then perform core.fail('no_employee', 'no employee is linked to the current user'); end if;
  if v_emp is distinct from hr.my_employee_id() then perform core.require_row('hr.employee', v_emp, 'write'); end if;
  select * into a from hr.attendance where employee_id = v_emp and checked_out_at is null for update;
  if not found then
    insert into hr.attendance (employee_id, check_in_method) values (v_emp, p_mode) returning * into a;
    return a.id;
  end if;
  update hr.attendance set checked_out_at = now(), check_out_method = p_mode where id = a.id;
  -- overtime of the day = hours worked that day beyond the schedule
  v_cal := hr.employee_calendar(v_emp, a.checked_in_at::date);
  if v_cal is not null then
    v_sched := core.work_hours(v_cal, date_trunc('day', a.checked_in_at), date_trunc('day', a.checked_in_at) + interval '1 day',
                               (select resource_id from hr.employee where id = v_emp));
    select coalesce(sum(extract(epoch from coalesce(checked_out_at, now()) - checked_in_at) / 3600.0), 0) into v_day
      from hr.attendance where employee_id = v_emp and checked_in_at::date = a.checked_in_at::date;
    update hr.attendance set overtime_hours = greatest(round(v_day - v_sched, 2), 0) where id = a.id;
  end if;
  return a.id;
end $$;
comment on function hr.attendance_toggle(bigint, hr.check_in_method) is '@action Clock in if the employee is out, clock out if in (default: the current user''s employee; someone else''s needs write access to that employee). Computes the day''s overtime on check-out. Returns the attendance id.';

create function hr.leave_before() returns trigger language plpgsql as $$
declare v_cal bigint; e hr.employee; t hr.leave_type; v_bal numeric;
begin
  if tg_op = 'UPDATE' and old.state in ('approved','refused','cancelled') and not core.in_action() then
    perform core.fail('leave_closed', 'an approved, refused or cancelled request cannot be edited');
  end if;
  select * into e from hr.employee where id = new.employee_id;
  select * into t from hr.leave_type where id = new.leave_type_id;
  new.company_id := e.company_id;
  v_cal := hr.employee_calendar(e.id, lower(new.period)::date);
  if v_cal is not null then
    new.hours := round(core.work_hours(v_cal, lower(new.period), upper(new.period)), 2);
    new.days := round(new.hours / nullif((select hours_per_day from core.work_calendar where id = v_cal), 0), 2);
  else
    new.days := greatest(round(extract(epoch from upper(new.period) - lower(new.period))::numeric / 86400, 2), 0.5);
    new.hours := new.days * 8;
  end if;
  if new.days <= 0 then perform core.fail('leave_no_working_time', 'the requested period contains no working time'); end if;
  if tg_op = 'INSERT' and t.requires_allocation then
    select remaining into v_bal from hr.leave_balance where employee_id = e.id and leave_type_id = t.id;
    if coalesce(v_bal, 0) - new.days < -(case when t.allows_negative then t.max_negative else 0 end) then
      perform core.fail('leave_balance', format('not enough %s: %s day(s) remaining, %s requested', t.name, coalesce(v_bal, 0), new.days),
                        'Ask HR for an allocation or pick another leave type.');
    end if;
  end if;
  if tg_op = 'INSERT' and t.approval = 'none' then new.state := 'approved'; end if;
  return new;
end $$;

create view hr.leave_balance with (security_invoker = true) as
  select e.id as employee_id, t.id as leave_type_id, t.name as leave_type,
         coalesce(a.days, 0) as allocated, coalesce(l.taken, 0) as taken, coalesce(l.pending, 0) as pending,
         coalesce(a.days, 0) - coalesce(l.taken, 0) - coalesce(l.pending, 0) as remaining
    from hr.employee e
    cross join hr.leave_type t
    left join lateral (select sum(days) as days from hr.leave_allocation x
                        where x.employee_id = e.id and x.leave_type_id = t.id and x.state = 'approved' and x.valid @> current_date) a on true
    left join lateral (select sum(days) filter (where state = 'approved') as taken, sum(days) filter (where state in ('requested','approved_once')) as pending
                         from hr.leave x where x.employee_id = e.id and x.leave_type_id = t.id
                          and lower(x.period) >= date_trunc('year', current_date)) l on true
   where t.active and (t.company_id is null or t.company_id = e.company_id);
comment on view hr.leave_balance is 'Time-off balance per employee and leave type for the current year: allocated, taken, pending, remaining (days).';

create trigger leave_before before insert or update of period, employee_id, leave_type_id on hr.leave
  for each row execute function hr.leave_before();

create function hr.leave_approve(p_leave_id bigint) returns text language plpgsql set app.action = 'on' as $$
declare l hr.leave; t hr.leave_type; e hr.employee; v_new text; v_off bigint;
begin
  select * into l from hr.leave where id = p_leave_id for update;
  if not found then perform core.fail('not_found', 'time-off request not found'); end if;
  if l.state not in ('requested','approved_once') then perform core.fail('leave_state', format('request is %s', l.state)); end if;
  perform hr.require_approver('leave', l.id, l.employee_id, l.company_id);
  select * into t from hr.leave_type where id = l.leave_type_id;
  select * into e from hr.employee where id = l.employee_id;
  v_new := case when t.approval = 'both' and l.state = 'requested' then 'approved_once' else 'approved' end;
  if v_new = 'approved' then
    insert into core.time_off (resource_id, company_id, name, kind, period) values (e.resource_id, l.company_id, t.name, 'leave', l.period) returning id into v_off;
  end if;
  update hr.leave set state = v_new, time_off_id = v_off,
         approved_by = case when l.state = 'requested' then core.uid() else approved_by end,
         second_approved_by = case when l.state = 'approved_once' then core.uid() end
   where id = l.id;
  perform core.emit('hr.leave.' || v_new, 'hr.leave', l.id, jsonb_build_object('employee_id', l.employee_id, 'days', l.days), l.company_id);
  return v_new;
end $$;
comment on function hr.leave_approve(bigint) is '@action Approve a time-off request (the employee''s manager or designated approver, or an HR officer; never one''s own). Types with double validation need two calls. On final approval the absence is written to the employee''s calendar. Returns the new state. [when state in (requested, approved_once)]';

create function hr.leave_refuse(p_leave_id bigint, p_reason text default null, p_cancel boolean default false) returns void
language plpgsql set app.action = 'on' as $$
declare l hr.leave;
begin
  select * into l from hr.leave where id = p_leave_id for update;
  if not found then perform core.fail('not_found', 'time-off request not found'); end if;
  if p_cancel then
    if l.employee_id is distinct from hr.my_employee_id() then
      perform core.require('hr', 'admin'); perform core.require_row('hr.leave', l.id, 'write');
    end if;
    if l.state = 'approved' and lower(l.period) < now() and core.perm_scope('hr', 'admin') is null and not core.is_maintenance() then
      perform core.fail('leave_started', 'time off that already started can only be cancelled by HR');
    end if;
  else
    perform hr.require_approver('leave', l.id, l.employee_id, l.company_id);
  end if;
  if l.state in ('refused','cancelled') then perform core.fail('leave_state', format('request is already %s', l.state)); end if;
  delete from core.time_off where id = l.time_off_id;
  update hr.leave set state = case when p_cancel then 'cancelled' else 'refused' end, reason = coalesce(p_reason, reason) where id = l.id;
end $$;
comment on function hr.leave_refuse(bigint, text, boolean) is '@action Refuse a time-off request (the employee''s manager or designated approver, or an HR officer), or with p_cancel cancel it (the employee themself before it starts, or HR). Frees the calendar and the balance. [when state in (requested, approved_once, approved)]';

-- overtime is decided by the employee's manager or HR, through hr.attendance_overtime_approve
create function hr.attendance_overtime_guard() returns trigger language plpgsql as $$
begin
  if core.in_action() or core.is_maintenance() then return new; end if;
  if (tg_op = 'INSERT' and new.overtime_status <> 'to_approve') or (tg_op = 'UPDATE' and new.overtime_status is distinct from old.overtime_status) then
    perform core.fail('overtime_decision', 'overtime is approved or refused by the employee''s manager or HR', 'Call hr.attendance_overtime_approve.', 'overtime_status');
  end if;
  return new;
end $$;
create trigger attendance_overtime_guard before insert or update of overtime_status on hr.attendance for each row execute function hr.attendance_overtime_guard();

create function hr.attendance_overtime_approve(p_attendance_id bigint, p_approve boolean default true) returns text language plpgsql set app.action = 'on' as $$
declare a hr.attendance;
begin
  select * into a from hr.attendance where id = p_attendance_id for update;
  if not found then perform core.fail('not_found', 'attendance not found'); end if;
  perform hr.require_approver('attendance', a.id, a.employee_id, a.company_id);
  update hr.attendance set overtime_status = case when p_approve then 'approved' else 'refused' end where id = a.id;
  return case when p_approve then 'approved' else 'refused' end;
end $$;
comment on function hr.attendance_overtime_approve(bigint, boolean) is '@action Approve the overtime of an attendance, or refuse it with p_approve = false (the employee''s manager or an HR officer; never one''s own). Returns the new status.';

-- entitlements: an HR officer grants them to others at once; anyone else's allocation waits for an HR officer's approval
create function hr.leave_allocation_before() returns trigger language plpgsql as $$
declare v_user bigint; v_officer boolean;
begin
  select company_id, user_id into new.company_id, v_user from hr.employee where id = new.employee_id;
  if core.in_action() then return new; end if;
  v_officer := core.is_maintenance() or (core.perm_scope('hr', 'admin') = 'all' and v_user is distinct from core.uid());
  if tg_op = 'INSERT' then
    if v_officer then new.state := 'approved'; end if;
  elsif old.state <> 'draft' and not v_officer then
    perform core.fail('allocation_decided', format('an %s allocation is changed by an HR officer', old.state), 'Request a new allocation instead.');
  end if;
  return new;
end $$;
create trigger leave_allocation_before before insert or update on hr.leave_allocation for each row execute function hr.leave_allocation_before();

create function hr.leave_allocation_approve(p_allocation_id bigint, p_approve boolean default true) returns text language plpgsql set app.action = 'on' as $$
declare a hr.leave_allocation;
begin
  perform core.require('hr', 'admin');
  perform core.require_row('hr.leave_allocation', p_allocation_id, 'write');
  select * into a from hr.leave_allocation where id = p_allocation_id for update;
  if not found then perform core.fail('not_found', 'allocation not found'); end if;
  if a.state <> 'draft' then perform core.fail('allocation_state', format('the allocation is already %s', a.state)); end if;
  if core.uid() is not null and (select user_id from hr.employee where id = a.employee_id) = core.uid() then
    perform core.fail('allocation_self_approval', 'you cannot decide on your own allocation', 'Another HR officer decides on it.');
  end if;
  update hr.leave_allocation set state = case when p_approve then 'approved' else 'refused' end where id = a.id;
  perform core.emit('hr.leave_allocation.' || case when p_approve then 'approved' else 'refused' end, 'hr.leave_allocation', a.id,
                    jsonb_build_object('employee_id', a.employee_id, 'days', a.days), a.company_id);
  return case when p_approve then 'approved' else 'refused' end;
end $$;
comment on function hr.leave_allocation_approve(bigint, boolean) is '@action Approve a requested time-off allocation (HR officers, never for themselves), or refuse it with p_approve = false. Only approved allocations count in the balance. Returns the new state. [when state in (draft)]';

-- what was submitted is what is approved and posted: from submission on, the amount and its booking change only through actions
create function hr.expense_before() returns trigger language plpgsql as $$
begin
  if old.state in ('submitted','approved','posted','paid') and not core.in_action()
     and (new.employee_id, new.company_id, new.name, new.date, new.variant_id, new.quantity, new.total, new.currency_id, new.tax_ids, new.paid_by,
          new.account_id, new.analytic_distribution, new.reinvoice_sales_order_id)
         is distinct from (old.employee_id, old.company_id, old.name, old.date, old.variant_id, old.quantity, old.total, old.currency_id, old.tax_ids, old.paid_by,
          old.account_id, old.analytic_distribution, old.reinvoice_sales_order_id) then
    perform core.fail('expense_submitted', format('a %s expense cannot be changed', old.state), 'Refuse it to send it back to the employee, who corrects it and submits it again.');
  end if;
  return new;
end $$;
create trigger expense_before before update on hr.expense for each row execute function hr.expense_before();

create function hr.accrue_leaves(p_on date default current_date) returns int language plpgsql as $$
declare a record; lv jsonb; v_months int; v_add numeric; n int := 0; v_due boolean;
begin
  for a in select al.*, p.levels, (select min(lower(c.valid)) from hr.contract c where c.employee_id = al.employee_id) as hired
             from hr.leave_allocation al join hr.accrual_plan p on p.id = al.accrual_plan_id and p.active
            where al.state = 'approved' and al.valid @> p_on for update of al loop
    v_months := (extract(year from age(p_on, coalesce(a.hired, lower(a.valid)))) * 12 + extract(month from age(p_on, coalesce(a.hired, lower(a.valid)))))::int;
    select x into lv from jsonb_array_elements(a.levels) x where (x ->> 'after_months')::int <= v_months order by (x ->> 'after_months')::int desc limit 1;
    continue when lv is null;
    v_due := case lv ->> 'frequency'
               when 'daily' then a.last_accrual_on is distinct from p_on
               when 'weekly' then extract(isodow from p_on) = 1 and a.last_accrual_on is distinct from p_on
               when 'yearly' then to_char(p_on, 'MM-DD') = '01-01' and a.last_accrual_on is distinct from p_on
               else extract(day from p_on) = 1 and a.last_accrual_on is distinct from p_on end;
    continue when not v_due;
    v_add := (lv ->> 'amount')::numeric / case when lv ->> 'unit' = 'hour' then 8 else 1 end;
    update hr.leave_allocation set days = least(days + v_add, coalesce((lv ->> 'cap')::numeric, days + v_add)), last_accrual_on = p_on where id = a.id;
    n := n + 1;
  end loop;
  return n;
end $$;
comment on function hr.accrue_leaves(date) is 'Daily job: add accrued time off to allocations that follow an accrual plan. Returns the number of allocations credited.';

-- expenses
create function hr.expense_submit(p_expense_id bigint) returns void language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('hr.expense', p_expense_id, 'write');
  update hr.expense set state = 'submitted' where id = p_expense_id and state in ('draft','refused');
  if not found then perform core.fail('expense_state', 'only draft or refused expenses can be submitted'); end if;
  perform core.emit('hr.expense.submitted', 'hr.expense', p_expense_id, '{}', (select company_id from hr.expense where id = p_expense_id));
end $$;
comment on function hr.expense_submit(bigint) is '@action Submit a draft expense to the approver. [when state in (draft, refused)]';

create function hr.expense_approve(p_expense_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare x hr.expense;
begin
  select * into x from hr.expense where id = p_expense_id for update;
  if not found then perform core.fail('not_found', 'expense not found'); end if;
  perform hr.require_approver('expense', x.id, x.employee_id, x.company_id);
  if x.state is distinct from 'submitted' then perform core.fail('expense_state', 'only submitted expenses can be approved'); end if;
  update hr.expense set state = 'approved', approved_by = core.uid() where id = x.id;
  perform core.emit('hr.expense.approved', 'hr.expense', x.id, '{}', x.company_id);
end $$;
comment on function hr.expense_approve(bigint) is '@action Approve a submitted expense (the employee''s manager or designated approver, or an HR officer; never one''s own). [when state in (submitted)]';

create function hr.expense_refuse(p_expense_id bigint, p_reason text) returns void language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('hr.expense', p_expense_id, 'write');
  update hr.expense set state = 'refused', refuse_reason = p_reason where id = p_expense_id and state in ('submitted','approved');
  if not found then perform core.fail('expense_state', 'only submitted or approved expenses can be refused'); end if;
  perform core.emit('hr.expense.refused', 'hr.expense', p_expense_id, jsonb_build_object('reason', p_reason), (select company_id from hr.expense where id = p_expense_id));
end $$;
comment on function hr.expense_refuse(bigint, text) is '@action Refuse a submitted or approved expense with a reason. [when state in (submitted, approved)]';

create function hr.expense_post(p_expense_id bigint) returns bigint language plpgsql set app.action = 'on' as $$
declare x hr.expense; e hr.employee; v_entry bigint; v_journal bigint; v_acc bigint; v_tax jsonb; v_excl numeric;
begin
  perform core.require('accounting', 'write');
  select * into x from hr.expense where id = p_expense_id for update;
  if not found then perform core.fail('not_found', 'expense not found'); end if;
  perform accounting.require_company_access(x.company_id);
  if x.state is distinct from 'approved' then perform core.fail('expense_state', 'only approved expenses can be posted'); end if;
  select * into e from hr.employee where id = x.employee_id;
  v_journal := coalesce(accounting.setting_id(x.company_id, 'expense_journal_id'), accounting.setting_id(x.company_id, 'purchase_journal_id'));
  v_acc := coalesce(x.account_id, accounting.product_account(x.variant_id, x.company_id, 'expense'), accounting.setting_id(x.company_id, 'expense_account_id'));
  if v_journal is null or v_acc is null then perform core.fail('missing_account', 'expense journal or account is not configured'); end if;
  -- total is tax-included: back out the tax, then book as a vendor bill on the employee
  v_tax := accounting.compute_taxes(x.tax_ids, x.total, 1, x.currency_id);
  v_excl := x.total - coalesce((select sum((t ->> 'amount')::numeric) from jsonb_array_elements(v_tax -> 'taxes') t), 0) * x.total / nullif((v_tax ->> 'total_included')::numeric, 0);
  insert into accounting.journal_entry (company_id, journal_id, type, party_id, currency_id, invoiced_on, date, ref, origin)
  values (x.company_id, v_journal, 'vendor_bill', e.party_id, x.currency_id, x.date, x.date, x.name, 'hr.expense:' || x.id) returning id into v_entry;
  insert into accounting.journal_line (journal_entry_id, kind, name, account_id, variant_id, quantity, unit_price, tax_ids, analytic_distribution)
  values (v_entry, 'product', x.name, v_acc, x.variant_id, 1, round(v_excl, 2), x.tax_ids, x.analytic_distribution);
  perform core.trust_begin(); perform accounting.journal_entry_post(v_entry); perform core.trust_end();
  update hr.expense set state = 'posted', journal_entry_id = v_entry where id = x.id;
  perform core.emit('hr.expense.posted', 'hr.expense', x.id, jsonb_build_object('journal_entry_id', v_entry), x.company_id);
  return v_entry;
end $$;
comment on function hr.expense_post(bigint) is '@action Post an approved expense to accounting as a bill payable to the employee (taxes backed out of the tax-included total). Reimburse it with accounting.register_payment. Returns the journal entry id. [when state in (approved)]';

create function hr.on_journal_entry_paid(p_journal_entry_id bigint, p_payload jsonb) returns void language plpgsql set app.action = 'on' as $$
declare x record;
begin
  for x in update hr.expense set state = 'paid' where journal_entry_id = p_journal_entry_id and state = 'posted' returning id, company_id loop
    perform core.emit('hr.expense.paid', 'hr.expense', x.id, jsonb_build_object('journal_entry_id', p_journal_entry_id), x.company_id);
  end loop;
end $$;
insert into core.hook (topic, handler) values ('accounting.journal_entry.paid', 'hr.on_journal_entry_paid');

-- =====================================================================
-- Payroll import: SORlean does not compute pay; a payroll provider does. Its run for a period (per employee: gross,
-- employer and employee social contributions, income tax withheld, other deductions, net pay) is imported and posted as
-- one entry in totals: wages and employer charges as expenses, what is owed to social security, the tax authority, others
-- and the employees as liabilities. Salaries are private: the amounts per employee are only in the payroll lines, which
-- only those who may post entries see (and each employee their own); no journal line names an employee.
-- =====================================================================
create table accounting.payroll_run (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text,
  period_start date not null,
  period_end   date not null,
  date       date not null,
  source     text,
  state      text not null default 'draft' check (state in ('draft','posted','cancelled')),
  journal_entry_id bigint references accounting.journal_entry,
  check (period_end >= period_start)
);
comment on table accounting.payroll_run is 'A payroll run imported from a payroll provider for a period (accounting.payroll_import), posted as one journal entry (accounting.payroll_post). | flags: audited, private';
comment on column accounting.payroll_run.date is 'Accounting date of the entry (usually the last day of the period).';
comment on column accounting.payroll_run.source is 'Where the run comes from: the payroll provider and its reference.';
comment on column accounting.payroll_run.state is '[action-only] draft -> posted (accounting.payroll_post), or cancelled.';
comment on column accounting.payroll_run.company_id is 'Company whose payroll it is (default: the request''s company).';
comment on column accounting.payroll_run.name is 'Label of the run, "Payroll YYYY-MM" of the period end when imported; becomes the reference of the posted entry.';
comment on column accounting.payroll_run.period_start is 'First day of the pay period.';
comment on column accounting.payroll_run.period_end is 'Last day of the pay period; one run per period and source unless cancelled.';
comment on column accounting.payroll_run.journal_entry_id is 'Journal entry the run was posted as, set by accounting.payroll_post; NULL while draft. A cancelled run keeps it, reversed.';

create table accounting.payroll_line (
  like core._base including all,
  payroll_run_id bigint not null references accounting.payroll_run on delete cascade,
  company_id bigint not null references core.company,
  employee_id bigint not null references hr.employee,
  gross      numeric not null default 0,
  employer_contributions numeric not null default 0,
  employee_contributions numeric not null default 0,
  income_tax numeric not null default 0,
  other_deductions numeric not null default 0,
  net_pay    numeric not null,
  analytic_distribution jsonb,
  constraint payroll_line_adds_up check (net_pay = gross - employee_contributions - income_tax - other_deductions)
);
comment on table accounting.payroll_line is 'One employee''s pay in a payroll run: net pay = gross - employee contributions - income tax withheld - other deductions; the employer''s contributions come on top. | flags: private';
comment on column accounting.payroll_line.other_deductions is 'Deductions paid on the employee''s behalf to others (attachment of earnings, union fees, pension top-ups).';
comment on column accounting.payroll_line.payroll_run_id is 'Payroll run the line belongs to.';
comment on column accounting.payroll_line.company_id is 'Company of the run; copied from the run by accounting.payroll_import.';
comment on column accounting.payroll_line.employee_id is 'Employee paid; matched on import by id, badge code or work e-mail within the company.';
comment on column accounting.payroll_line.gross is 'Gross pay for the period before any deduction, in the company''s currency.';
comment on column accounting.payroll_line.employer_contributions is 'Social security contributions the employer pays on top of the gross, in the company''s currency; booked as an expense, not deducted from pay.';
comment on column accounting.payroll_line.employee_contributions is 'Social security contributions withheld from the employee''s gross pay, in the company''s currency.';
comment on column accounting.payroll_line.income_tax is 'Income tax withheld at source from the gross pay, in the company''s currency.';
comment on column accounting.payroll_line.net_pay is 'What the employee receives, in the company''s currency: gross less employee contributions, income tax and other deductions; a line that does not add up is rejected.';
comment on column accounting.payroll_line.analytic_distribution is 'Share of this employee''s gross pay and employer contributions per analytic account: {"<analytic_account_id>": percent}; the posted entry groups wages by it. NULL = no analytic split.';

create function accounting.payroll_import(p_company_id bigint, p_period_start date, p_period_end date, p_lines jsonb,
                                          p_date date default null, p_source text default null) returns bigint
language plpgsql set app.action = 'on' as $$
declare v_run bigint; x jsonb; v_emp bigint; n int := 0;
begin
  perform core.require('accounting', 'write');
  perform accounting.require_company_access(p_company_id);
  if exists (select 1 from accounting.payroll_run where company_id = p_company_id and state <> 'cancelled'
              and period_start = p_period_start and period_end = p_period_end and source is not distinct from p_source) then
    perform core.fail('payroll_duplicate', format('a payroll run for %s to %s is already imported', p_period_start, p_period_end),
                      'Cancel it first (accounting.payroll_cancel) to import it again.');
  end if;
  insert into accounting.payroll_run (company_id, name, period_start, period_end, date, source)
  values (p_company_id, 'Payroll ' || to_char(p_period_end, 'YYYY-MM'), p_period_start, p_period_end, coalesce(p_date, p_period_end), p_source)
  returning id into v_run;
  for x in select * from jsonb_array_elements(p_lines) loop
    n := n + 1;
    -- the employee, by id, badge code or work e-mail
    select id into v_emp from hr.employee
     where company_id = p_company_id
       and (id = (x ->> 'employee_id')::bigint or badge_code = x ->> 'badge_code' or work_email = (x ->> 'work_email')::citext)
     order by id limit 1;
    if v_emp is null then
      perform core.fail('unknown_employee', format('line %s: no employee %s in this company', n, coalesce(x ->> 'employee_id', x ->> 'badge_code', x ->> 'work_email', '(none given)')),
                        'Give employee_id, badge_code or work_email of an employee of the company.', 'lines');
    end if;
    if round(coalesce((x ->> 'net_pay')::numeric, 0), 2) <> round(coalesce((x ->> 'gross')::numeric, 0), 2) - round(coalesce((x ->> 'employee_contributions')::numeric, 0), 2)
                                                           - round(coalesce((x ->> 'income_tax')::numeric, 0), 2) - round(coalesce((x ->> 'other_deductions')::numeric, 0), 2) then
      perform core.fail('payroll_line_unbalanced', format('line %s (%s): net pay is not gross less contributions, tax and deductions', n, (select name from hr.employee where id = v_emp)),
                        'Check the amounts the payroll provider exported.', 'lines');
    end if;
    insert into accounting.payroll_line (payroll_run_id, company_id, employee_id, gross, employer_contributions, employee_contributions, income_tax, other_deductions, net_pay, analytic_distribution)
    values (v_run, p_company_id, v_emp, round(coalesce((x ->> 'gross')::numeric, 0), 2), round(coalesce((x ->> 'employer_contributions')::numeric, 0), 2),
            round(coalesce((x ->> 'employee_contributions')::numeric, 0), 2), round(coalesce((x ->> 'income_tax')::numeric, 0), 2),
            round(coalesce((x ->> 'other_deductions')::numeric, 0), 2), round((x ->> 'net_pay')::numeric, 2), nullif(x -> 'analytic_distribution', 'null'::jsonb));
  end loop;
  if n = 0 then perform core.fail('payroll_empty', 'the payroll run has no line'); end if;
  return v_run;
end $$;
comment on function accounting.payroll_import(bigint, date, date, jsonb, date, text) is '@action Import a payroll provider''s run for a period: p_lines = [{employee_id | badge_code | work_email, gross, employer_contributions, employee_contributions, income_tax, other_deductions, net_pay, analytic_distribution}], each with net_pay = gross - employee_contributions - income_tax - other_deductions (amounts in the company''s currency, rounded to two decimals). One run per period and source. Returns the run id, in draft: post it with accounting.payroll_post.';

create function accounting.payroll_post(p_payroll_run_id bigint) returns bigint language plpgsql set app.action = 'on' as $$
declare r accounting.payroll_run; v_wages bigint; v_charges bigint; v_social bigint; v_tax bigint; v_net bigint; v_other bigint; v_entry bigint;
begin
  perform core.require_row('accounting.payroll_run', p_payroll_run_id, 'write');
  select * into r from accounting.payroll_run where id = p_payroll_run_id for update;
  if r.state <> 'draft' then perform core.fail('payroll_not_draft', format('the payroll run is %s', r.state)); end if;
  v_wages := accounting.setting_id(r.company_id, 'payroll_wages_account_id');
  v_charges := coalesce(accounting.setting_id(r.company_id, 'payroll_employer_charges_account_id'), v_wages);
  v_social := accounting.setting_id(r.company_id, 'payroll_social_security_account_id');
  v_tax := coalesce(accounting.setting_id(r.company_id, 'payroll_tax_account_id'), v_social);
  v_net := coalesce(accounting.setting_id(r.company_id, 'payroll_net_payable_account_id'), accounting.setting_id(r.company_id, 'employee_payable_account_id'));
  v_other := coalesce(accounting.setting_id(r.company_id, 'payroll_deductions_account_id'), v_net);
  if v_wages is null or v_social is null or v_net is null then
    perform core.fail('missing_account', 'the payroll accounts are not configured',
                      'Set the company settings payroll_wages_account_id, payroll_social_security_account_id and payroll_net_payable_account_id.');
  end if;
  insert into accounting.journal_entry (company_id, journal_id, type, date, currency_id, ref, origin)
  values (r.company_id, accounting.setting_id(r.company_id, 'misc_journal_id'), 'entry', accounting.open_date(r.company_id, r.date),
          (select currency_id from core.company where id = r.company_id), r.name, coalesce(r.source, r.name))
  returning id into v_entry;
  -- totals only: the journal is read more widely than salaries may be, so no line names an employee (the detail stays in
  -- the private payroll lines); expenses keep their analytic distribution
  insert into accounting.journal_line (journal_entry_id, company_id, account_id, name, debit, credit, analytic_distribution)
  select v_entry, r.company_id, x.account_id, x.name, greatest(x.amount, 0), greatest(-x.amount, 0), x.distribution
    from (select v_wages as account_id, 'Gross pay' as name, sum(l.gross) as amount, l.analytic_distribution as distribution, 1 as k
            from accounting.payroll_line l where l.payroll_run_id = r.id group by l.analytic_distribution
          union all
          select v_charges, 'Employer contributions', sum(l.employer_contributions), l.analytic_distribution, 2
            from accounting.payroll_line l where l.payroll_run_id = r.id group by l.analytic_distribution
          union all
          select v_social, 'Social security contributions', -sum(l.employee_contributions + l.employer_contributions), null, 3
            from accounting.payroll_line l where l.payroll_run_id = r.id
          union all
          select v_tax, 'Income tax withheld', -sum(l.income_tax), null, 4 from accounting.payroll_line l where l.payroll_run_id = r.id
          union all
          select v_other, 'Other deductions', -sum(l.other_deductions), null, 5 from accounting.payroll_line l where l.payroll_run_id = r.id
          union all
          select v_net, 'Net pay', -sum(l.net_pay), null, 6 from accounting.payroll_line l where l.payroll_run_id = r.id) x
   where x.amount <> 0
   order by x.k;
  perform core.trust_begin(); perform accounting.journal_entry_post(v_entry); perform core.trust_end();
  update accounting.payroll_run set state = 'posted', journal_entry_id = v_entry where id = r.id;
  perform core.emit('accounting.payroll_run.posted', 'accounting.payroll_run', r.id, jsonb_build_object('journal_entry_id', v_entry), r.company_id);
  return v_entry;
end $$;
comment on function accounting.payroll_post(bigint) is '@action Post a payroll run as one entry, dated the run''s date (or the first open day), in totals so that no journal line names an employee: gross pay and employer contributions as expenses (payroll_wages_account_id, payroll_employer_charges_account_id, per analytic distribution), social security contributions (payroll_social_security_account_id), income tax withheld (payroll_tax_account_id), other deductions (payroll_deductions_account_id) and net pay (payroll_net_payable_account_id) as liabilities. The amounts per employee stay in the private payroll lines. Returns the entry id. [when state in (draft)]';

create function accounting.payroll_cancel(p_payroll_run_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare r accounting.payroll_run;
begin
  perform core.require_row('accounting.payroll_run', p_payroll_run_id, 'write');
  select * into r from accounting.payroll_run where id = p_payroll_run_id for update;
  if r.state = 'cancelled' then return; end if;
  if r.state = 'posted' then
    perform core.trust_begin(); perform accounting.journal_entry_reverse(r.journal_entry_id, accounting.open_date(r.company_id, r.date), 'payroll run cancelled', true); perform core.trust_end();
  end if;
  update accounting.payroll_run set state = 'cancelled' where id = r.id;
end $$;
comment on function accounting.payroll_cancel(bigint) is '@action Cancel a payroll run (a posted one is reversed), so the corrected run can be imported again. [when state in (draft, posted)]';

-- recruitment
create function hr.applicant_hire(p_applicant_id bigint, p_start_date date default current_date, p_wage numeric default null) returns bigint
language plpgsql set app.action = 'on' as $$
declare a hr.applicant; v_emp bigint;
begin
  perform core.require_row('hr.applicant', p_applicant_id, 'write');
  select * into a from hr.applicant where id = p_applicant_id for update;
  if a.status is distinct from 'open' then perform core.fail('applicant_closed', 'applicant does not exist or is already hired/refused'); end if;
  insert into hr.employee (company_id, name, party_id, department_id, job_id, job_title, work_email)
  values (coalesce(a.company_id, core.company_id()), a.name, a.party_id, coalesce(a.department_id, (select department_id from hr.job where id = a.job_id)),
          a.job_id, (select name from hr.job where id = a.job_id), null)
  returning id into v_emp;
  insert into hr.employee_private (employee_id, private_email, private_phone) values (v_emp, a.email, a.phone);
  update hr.person_skill set employee_id = v_emp, applicant_id = null where applicant_id = a.id;
  if coalesce(p_wage, a.salary_proposed) is not null then
    insert into hr.contract (company_id, employee_id, name, valid, wage, job_id, department_id, state)
    values (coalesce(a.company_id, core.company_id()), v_emp, 'Contract - ' || a.name, daterange(p_start_date, null), coalesce(p_wage, a.salary_proposed), a.job_id, a.department_id, 'draft');
  end if;
  update hr.applicant set status = 'hired', employee_id = v_emp,
         stage_id = coalesce((select id from core.stage where scope = 'hr.applicant' and is_won order by sequence limit 1), stage_id) where id = a.id;
  update hr.job set openings = greatest(openings - 1, 0) where id = a.job_id;
  perform core.emit('hr.applicant.hired', 'hr.applicant', a.id, jsonb_build_object('employee_id', v_emp), a.company_id);
  return v_emp;
end $$;
comment on function hr.applicant_hire(bigint, date, numeric) is '@action Hire an applicant: creates the employee (carrying over contact details and skills) and a draft contract when a wage is known. Returns the employee id. [when status in (open)]';

create function hr.applicant_refuse(p_applicant_id bigint, p_reason text default null, p_template_code text default null) returns void
language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('hr.applicant', p_applicant_id, 'write');
  update hr.applicant set status = 'refused', refuse_reason = p_reason, active = false where id = p_applicant_id and status = 'open';
  if not found then perform core.fail('applicant_closed', 'applicant does not exist or is already hired/refused'); end if;
  if p_template_code is not null then perform core.trust_begin(); perform comms.send_template(p_template_code, p_applicant_id); perform core.trust_end(); end if;
end $$;
comment on function hr.applicant_refuse(bigint, text, text) is '@action Refuse an applicant with a reason code (core.lookup scope hr.refuse_reason), optionally e-mailing a template. [when status in (open)]';

create function hr.employee_depart(p_employee_id bigint, p_date date, p_reason text, p_note text default null) returns void
language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('hr.employee', p_employee_id, 'write');
  update hr.employee set departed_on = p_date, departure_reason = p_reason, departure_note = p_note, active = (p_date > current_date) where id = p_employee_id;
  update hr.contract set valid = daterange(lower(valid), p_date, '[]'), state = case when p_date <= current_date then 'expired' else state end
   where employee_id = p_employee_id and state = 'running' and valid @> p_date;
  update hr.leave_allocation set valid = daterange(lower(valid), p_date, '[]') where employee_id = p_employee_id and valid @> p_date;
end $$;
comment on function hr.employee_depart(bigint, date, text, text) is '@action Register an employee''s departure: sets the departure date and reason (core.lookup scope hr.departure_reason), ends the running contract and allocations, archives the employee once the date has passed.';

create view hr.org_chart with (security_invoker = true) as
  with recursive t as (
    select id, name, manager_id, department_id, job_title, 0 as depth, array[id] as path from hr.employee where manager_id is null and active
    union all
    select e.id, e.name, e.manager_id, e.department_id, e.job_title, t.depth + 1, t.path || e.id from hr.employee e join t on e.manager_id = t.id where e.active and not e.id = any(t.path))
  select * from t;
comment on view hr.org_chart is 'Reporting hierarchy of active employees with depth and path from the top.';
