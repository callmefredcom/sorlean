-- =====================================================================
-- SORlean · 12_web — websites and pages, e-commerce, blog, forum,
-- e-learning, surveys, gamification. Rendering is the front end's job:
-- the database stores content and enforces the business rules.
-- =====================================================================

create table web.site (
  like core._base including all,
  company_id bigint not null default core.company_id() references core.company,
  name       text not null,
  domain     text unique,
  default_lang text not null default 'en',
  languages  text[] not null default '{en}',
  price_list_ids bigint[] not null default '{}',
  team_id    bigint references crm.team,
  owner_id   bigint references core.app_user,
  warehouse_id bigint references inventory.warehouse,
  theme      jsonb not null default '{}',
  settings   jsonb not null default '{}',
  active     boolean not null default true
);
comment on table web.site is 'A public website of a company. theme = colours, fonts, header/footer; settings = e-commerce checkout options, social links, analytics, cookie bar. owner_id is the default salesperson for online orders.';
comment on column web.site.company_id is 'Company that runs the site; its pages, visitors, carts and enquiries belong to it.';
comment on column web.site.name is 'Name of the website, shown in its header and page titles.';
comment on column web.site.domain is 'Public host name of the site, unique across sites; the storefront serving it is pointed at this address.';
comment on column web.site.default_lang is 'Language of the pages that have no lang, as a code (en, fr).';
comment on column web.site.languages is 'Language codes the site is offered in; a page can have one translation per code.';
comment on column web.site.price_list_ids is 'Price lists shoppers can buy at, in preference order; the first one prices new carts.';
comment on column web.site.team_id is 'Sales team that online orders and website enquiries are assigned to.';
comment on column web.site.owner_id is 'Default salesperson of online orders and website enquiries.';
comment on column web.site.warehouse_id is 'Warehouse online orders are delivered from.';
comment on column web.site.theme is 'Look of the site: primary and accent colours, font, header style and footer columns (keys primary, accent, font, header, footer).';
comment on column web.site.settings is 'Site options: checkout (guest, steps), cookie_bar, social (network: address), analytics, contact_email (else the company''s), opening_hours (lines shown on the contact page).';
comment on column web.site.active is 'An inactive site is not served: visits, carts and pages are refused for it.';
alter table comms.channel add foreign key (livechat_site_id) references web.site on delete set null;

create table web.page (
  like core._base including all,
  site_id    bigint references web.site on delete cascade,
  kind       text not null default 'page' check (kind in ('page','layout','snippet','template','redirect_target')),
  url        text,
  name       text not null,
  content    text not null default '',
  seo        jsonb not null default '{}',
  visibility text not null default 'public' check (visibility in ('public','signed_in','password','restricted')),
  password_hash text,
  is_published boolean not null default false,
  publish_at timestamptz,
  is_homepage boolean not null default false,
  parent_id  bigint references web.page on delete set null,
  lang       text,
  translation_of_id bigint references web.page on delete set null,
  published_version_id bigint,
  company_id bigint references core.company,
  unique nulls not distinct (site_id, url, lang)
);
comment on table web.page is 'A web page, layout or reusable block. `content` is the DRAFT the editors work on; what visitors see is the version web.page_publish froze (published_version_id), so edits never leak before publishing. seo = {title, description, keywords, og_image}; lang + translation_of_id tie the locales of one page together.';
comment on column web.page.is_published is '[action-only] Set by web.page_publish / web.page_unpublish.';
comment on column web.page.published_version_id is 'The frozen version visitors see (server set; see web.live_page).';
comment on column web.page.lang is 'Locale of this page, e.g. fr; NULL = the site''s default language.';
comment on column web.page.password_hash is 'crypt() hash of the password of a page with visibility password; never returned by the API.';
comment on column web.page.company_id is 'Company of the page''s site (server set): the page is seen within that company only.';
comment on column web.page.site_id is 'Site the page belongs to; deleted with it.';
comment on column web.page.kind is '''page'' = a page visitors open at its url; ''layout'' = the frame around pages ({{menu}}, {{content}}); ''snippet'' = a reusable block; ''template'' = a starting point for new pages; ''redirect_target'' = exists only as the destination of a redirect.';
comment on column web.page.url is 'Path of the page on the site (/about), unique per site and language; layouts and blocks use an internal path (_layout/default).';
comment on column web.page.name is 'Title of the page, shown in the editor and as the page heading.';
comment on column web.page.content is 'HTML draft the editors work on, with placeholders the site fills ({{contact_form}}, {{shop_products}}, {{menu}}); visitors see the published version, never this.';
comment on column web.page.seo is 'Search and sharing data: title, description, keywords, og_image (address of the share image).';
comment on column web.page.visibility is 'Who may open the live page: ''public'' = everyone; ''signed_in'' = signed-in visitors; ''password'' = visitors who enter the page''s password; ''restricted'' = a chosen group only. The storefront serves public pages only.';
comment on column web.page.publish_at is 'When the published version goes live, for scheduled publishing (web.page_publish); NULL = at once. Visitors see nothing of the page before then.';
comment on column web.page.is_homepage is 'Whether this is the site''s home page, served at its root.';
comment on column web.page.parent_id is 'Page this one sits under in the site tree (breadcrumbs, child pages); NULL = top level.';
comment on column web.page.translation_of_id is 'For a translated page: the original it translates, so the locales of one page stay together; NULL = the original.';

create table web.page_version (
  like core._base including all,
  page_id  bigint not null references web.page on delete cascade,
  number   int not null,
  content  text not null,
  seo      jsonb not null default '{}',
  name     text not null,
  note     text,
  unique (page_id, number)
);
comment on table web.page_version is 'Content history of a page: one frozen snapshot per publish or explicit save, so any published state can be inspected and restored (web.page_restore).';
comment on column web.page_version.page_id is 'Page the snapshot belongs to; deleted with it.';
comment on column web.page_version.number is 'Version number, 1 for the first publish and counting up per page.';
comment on column web.page_version.content is 'Frozen HTML of the page as published; what visitors see while this is the page''s published version.';
comment on column web.page_version.seo is 'Frozen search and sharing data of this version.';
comment on column web.page_version.name is 'Title of the page when it was frozen.';
comment on column web.page_version.note is 'Editor''s note on what this publish changed.';
alter table web.page add foreign key (published_version_id) references web.page_version on delete set null;

create table web.menu (
  like core._base including all,
  site_id   bigint not null references web.site on delete cascade,
  parent_id bigint references web.menu on delete cascade,
  name      text not null,
  url       text,
  page_id   bigint references web.page on delete set null,
  sequence  int not null default 10,
  new_window boolean not null default false,
  mega_content text
);
comment on table web.menu is 'Navigation menu entry of a site.';
comment on column web.menu.site_id is 'Site whose navigation the entry is in.';
comment on column web.menu.parent_id is 'Entry this one drops down from; NULL = top-level entry.';
comment on column web.menu.name is 'Label shown in the navigation.';
comment on column web.menu.url is 'Address the entry links to (a path or an external address); NULL = the page''s url.';
comment on column web.menu.page_id is 'Page the entry opens; its url is used when url is NULL.';
comment on column web.menu.sequence is 'Order among the entries of the same level (lowest first).';
comment on column web.menu.new_window is 'Whether the link opens in a new browser tab.';
comment on column web.menu.mega_content is 'HTML of a mega-menu panel shown under the entry instead of a plain list of children; NULL = plain menu.';

create table web.redirect (
  like core._base including all,
  site_id  bigint references web.site on delete cascade,
  url_from text not null,
  url_to   text,
  code     smallint not null default 301 check (code in (301, 302, 308, 404)),
  active   boolean not null default true
);
comment on table web.redirect is 'URL rewrite / redirect rule.';
comment on column web.redirect.site_id is 'Site the rule applies to; NULL = every site of the company.';
comment on column web.redirect.url_from is 'Path the visitor requests (/catalogue).';
comment on column web.redirect.url_to is 'Path or address the visitor is sent to; NULL for a 404 rule.';
comment on column web.redirect.code is 'HTTP answer: 301 = moved permanently; 302 = temporary redirect; 308 = permanent redirect that keeps the request method; 404 = the old address is gone.';
comment on column web.redirect.active is 'Whether the rule is applied; an inactive rule is kept for later.';

create table web.visitor (
  like core._base including all,
  site_id    bigint references web.site on delete cascade,
  token      text not null unique default encode(gen_random_bytes(16), 'hex'),
  party_id bigint references core.party on delete set null,
  country_id bigint references core.country,
  lang       text,
  tz         text,
  first_seen_at timestamptz not null default now(),
  last_seen_at  timestamptz not null default now(),
  visit_count int not null default 1,
  company_id bigint references core.company
);
comment on table web.visitor is 'An anonymous or identified browser visiting a site (tracked with consent).';
comment on column web.visitor.token is 'Secret the visitor''s browser keeps: it proves the cart and the visits are theirs; never returned by the API.';
comment on column web.visitor.company_id is 'Company of the visitor''s site (server set): the visitor is seen within that company only.';
comment on column web.visitor.site_id is 'Site the browser visits; a visitor is tracked per site.';
comment on column web.visitor.party_id is 'Person the visitor turned out to be: the signed-in customer, or the one who checked a cart out; NULL = anonymous.';
comment on column web.visitor.country_id is 'Country the visitor browses from, when known.';
comment on column web.visitor.lang is 'Language the visitor browses in, as a code (fr), from the last recorded view.';
comment on column web.visitor.tz is 'Time zone of the visitor''s browser (an IANA name such as Europe/Brussels), when the head reports it.';
comment on column web.visitor.first_seen_at is 'First recorded page view.';
comment on column web.visitor.last_seen_at is 'Most recent page view.';
comment on column web.visitor.visit_count is 'Number of visits: one more each time the visitor comes back after 30 idle minutes.';

create function web.site_company() returns trigger language plpgsql as $$
begin
  new.company_id := coalesce((select s.company_id from web.site s where s.id = new.site_id), new.company_id, core.company_id());
  return new;
end $$;
comment on function web.site_company() is 'Trigger: a page or visitor belongs to the company of its site.';
create trigger site_company before insert or update of site_id, company_id on web.page for each row execute function web.site_company();
create trigger site_company before insert or update of site_id, company_id on web.visitor for each row execute function web.site_company();

create table web.page_view (
  id         bigint generated always as identity primary key,
  visitor_id bigint not null references web.visitor on delete cascade,
  viewed_at  timestamptz not null default now(),
  url        text not null,
  page_id    bigint references web.page on delete set null,
  product_id bigint references catalog.product on delete cascade,
  referrer   text
);
comment on table web.page_view is 'A page or product viewed by a visitor.';
comment on column web.page_view.visitor_id is 'Browser that viewed the page; deleted with it.';
comment on column web.page_view.viewed_at is 'When the page was viewed.';
comment on column web.page_view.url is 'Path viewed, as the browser requested it (1 to 2000 characters).';
comment on column web.page_view.page_id is 'Website page viewed, when the address is one of the site''s pages.';
comment on column web.page_view.product_id is 'Product whose shop page was viewed.';
comment on column web.page_view.referrer is 'Address of the page the visitor came from (search engine, social network); NULL = typed in or unknown.';
create index on web.page_view (visitor_id, viewed_at desc);

-- e-commerce ------------------------------------------------------------
create table web.shop_category (
  like core._base including all,
  site_id   bigint references web.site on delete cascade,
  parent_id bigint references web.shop_category on delete cascade,
  name      text not null,
  description text,
  sequence  int not null default 10
);
comment on table web.shop_category is 'Category of the online shop (independent of the internal product category).';
comment on column web.shop_category.site_id is 'Site whose shop the category is in.';
comment on column web.shop_category.parent_id is 'Parent category in the shop''s tree; NULL = top level.';
comment on column web.shop_category.name is 'Category name shown to shoppers.';
comment on column web.shop_category.description is 'Introduction shown at the top of the category page.';
comment on column web.shop_category.sequence is 'Order among the categories of the same level (lowest first).';

create table web.shop_category_product (
  category_id bigint not null references web.shop_category on delete cascade,
  product_id  bigint not null references catalog.product on delete cascade,
  primary key (category_id, product_id)
);
comment on table web.shop_category_product is 'Products shown in a shop category.';
comment on column web.shop_category_product.category_id is 'Shop category the product is listed in.';
comment on column web.shop_category_product.product_id is 'Product listed; shoppers see it only while it is published and sellable.';

create table web.wishlist (
  like core._base including all,
  party_id bigint references core.party on delete cascade,
  visitor_id bigint references web.visitor on delete cascade,
  variant_id bigint not null references catalog.variant on delete cascade,
  site_id    bigint references web.site on delete cascade,
  notify_back_in_stock boolean not null default false,
  check (num_nonnulls(party_id, visitor_id) >= 1)
);
comment on table web.wishlist is 'Product a customer saved for later, optionally asking to be told when it is back in stock.';
comment on column web.wishlist.party_id is 'Customer who saved the product; NULL for a shopper who is not signed in (then visitor_id is set).';
comment on column web.wishlist.visitor_id is 'Browser that saved the product, for shoppers not signed in; at least one of party_id and visitor_id is set.';
comment on column web.wishlist.variant_id is 'Product variant saved for later.';
comment on column web.wishlist.site_id is 'Shop the product was saved on.';
comment on column web.wishlist.notify_back_in_stock is 'Whether the customer asked to be told when the variant is available again.';

alter table sales.sales_order
  add column site_id bigint references web.site,
  add column visitor_id bigint references web.visitor on delete set null,
  add column cart_reminder_sent_at timestamptz;
comment on column sales.sales_order.site_id is 'Website the order was placed on; a draft order with site_id is a shopping cart.';
comment on column sales.sales_order.visitor_id is 'Anonymous web visitor whose shopping cart this draft order is; the cart is theirs by visitor token until web.cart_checkout identifies the customer.';
comment on column sales.sales_order.cart_reminder_sent_at is 'When the abandoned-cart reminder e-mail was queued (web.cart_remind); NULL = not sent. Each cart gets one reminder.';

-- blog --------------------------------------------------------------------
create table web.blog (
  like core._base including all,
  site_id  bigint references web.site on delete cascade,
  name     text not null,
  subtitle text,
  active   boolean not null default true
);
comment on table web.blog is 'A blog of a site.';
comment on column web.blog.site_id is 'Site the blog is published on.';
comment on column web.blog.name is 'Name of the blog.';
comment on column web.blog.subtitle is 'Tagline shown under the blog name.';
comment on column web.blog.active is 'An inactive blog and its posts are no longer shown to visitors.';

create table web.blog_post (
  like core._base including all,
  blog_id   bigint not null references web.blog on delete cascade,
  author_id bigint references core.party,
  title     text not null,
  subtitle  text,
  teaser    text,
  content   text not null default '',
  cover     jsonb not null default '{}',
  seo       jsonb not null default '{}',
  is_published boolean not null default false,
  published_at timestamptz,
  views     int not null default 0
);
comment on table web.blog_post is 'A blog article. Tags via core.tag (scope web.blog_post); comments are comms.message rows.';
comment on column web.blog_post.blog_id is 'Blog the article is in; deleted with it.';
comment on column web.blog_post.author_id is 'Person shown as the author.';
comment on column web.blog_post.title is 'Headline of the article.';
comment on column web.blog_post.subtitle is 'Secondary headline under the title.';
comment on column web.blog_post.teaser is 'Short summary shown in the post list and the feed.';
comment on column web.blog_post.content is 'HTML body of the article.';
comment on column web.blog_post.cover is 'Cover image shown above the article and in lists, as {url, alt}; {} = none.';
comment on column web.blog_post.seo is 'Search and sharing data of the post: title, description, og_image.';
comment on column web.blog_post.is_published is 'Whether visitors can read the post; the editor publishes and unpublishes a post in one click.';
comment on column web.blog_post.published_at is 'When the post goes live; a published post is shown only once this time has passed. NULL = as soon as it is published.';
comment on column web.blog_post.views is 'Number of times the post was read.';

-- forum -------------------------------------------------------------------
create table web.forum (
  like core._base including all,
  site_id  bigint references web.site on delete cascade,
  name     text not null,
  mode     text not null default 'questions' check (mode in ('questions','discussions')),
  description text,
  visibility text not null default 'public' check (visibility in ('public','signed_in','private')),
  karma_rules jsonb not null default '{"ask":3,"answer":3,"upvote":5,"downvote":50,"comment":3,"edit_others":300,"close_others":500,"moderate":1000,"gain_upvote":10,"gain_accept":15,"loss_downvote":-2}',
  active   boolean not null default true
);
comment on table web.forum is 'Community Q&A or discussion board. karma_rules = karma needed for each action and karma gained/lost by authors.';
comment on column web.forum.site_id is 'Site the forum is part of.';
comment on column web.forum.name is 'Name of the forum.';
comment on column web.forum.mode is '''questions'' = Q&A: answers are voted on and one can be accepted; ''discussions'' = threads of replies in order.';
comment on column web.forum.description is 'Introduction shown on the forum page.';
comment on column web.forum.visibility is 'Who may read it: ''public'' = everyone; ''signed_in'' = signed-in users; ''private'' = members given access only.';
comment on column web.forum.karma_rules is 'Karma needed for each action (ask, answer, upvote, downvote, comment, edit_others, close_others, moderate) and what authors gain or lose (gain_upvote, gain_accept, loss_downvote). Enforced by the database; staff with web write access are exempt.';
comment on column web.forum.active is 'An inactive forum is closed to reading and posting but kept.';

create table web.forum_post (
  like core._base including all,
  forum_id  bigint not null references web.forum on delete cascade,
  parent_id bigint references web.forum_post on delete cascade,
  author_id bigint not null default core.uid() references core.app_user,
  title     text,
  content   text not null,
  state     text not null default 'active' check (state in ('active','pending','closed','offensive','flagged')),
  is_accepted boolean not null default false,
  vote_score int not null default 0,
  views     int not null default 0,
  closed_reason text,
  check (parent_id is not null or title is not null)
);
comment on table web.forum_post is 'Question (parent_id NULL) or answer in a forum. Comments are comms.message rows; tags via core.tag (scope web.forum_post).';
comment on column web.forum_post.vote_score is 'Sum of votes (server computed).';
comment on column web.forum_post.state is '[action-only] active | pending | closed | offensive | flagged — changed by web.forum_post_moderate.';
comment on column web.forum_post.forum_id is 'Forum the post is in; deleted with it.';
comment on column web.forum_post.parent_id is 'For an answer: the question it answers; NULL = a question, which then needs a title.';
comment on column web.forum_post.author_id is 'User who wrote it; needs the forum''s ask or answer karma unless they are staff.';
comment on column web.forum_post.title is 'Title of a question; NULL for an answer.';
comment on column web.forum_post.content is 'Text of the question or answer.';
comment on column web.forum_post.is_accepted is 'Whether the question''s author (or a moderator) marked this answer as the accepted one (web.forum_accept_answer); one per question.';
comment on column web.forum_post.views is 'Number of times the question was opened.';
comment on column web.forum_post.closed_reason is 'Why a moderator closed the post or marked it offensive (web.forum_post_moderate); NULL otherwise.';

create table web.forum_vote (
  post_id bigint not null references web.forum_post on delete cascade,
  user_id bigint not null references core.app_user on delete cascade,
  vote    smallint not null check (vote in (-1, 1)),
  primary key (post_id, user_id)
);
comment on table web.forum_vote is 'A user''s up or down vote on a post.';
comment on column web.forum_vote.post_id is 'Post voted on.';
comment on column web.forum_vote.user_id is 'User who voted; one vote per user and post.';
comment on column web.forum_vote.vote is '1 = up, -1 = down. Cast through web.forum_vote, which also moves the author''s karma.';

-- e-learning -------------------------------------------------------------
create table web.course (
  like core._base including all,
  site_id  bigint references web.site on delete cascade,
  name     text not null,
  description text,
  kind     text not null default 'training' check (kind in ('training','documentation')),
  enrollment text not null default 'public' check (enrollment in ('public','invite','payment')),
  visibility text not null default 'public' check (visibility in ('public','signed_in','members')),
  product_id bigint references catalog.product,
  owner_id bigint references core.app_user,
  karma_on_completion int not null default 0,
  is_published boolean not null default false,
  active   boolean not null default true
);
comment on table web.course is 'An e-learning course (or documentation space). Paid courses are sold through product_id.';
comment on column web.course.site_id is 'Site the course is offered on.';
comment on column web.course.name is 'Title of the course.';
comment on column web.course.description is 'What the course covers, shown on its page.';
comment on column web.course.kind is '''training'' = lessons followed in order, with progress and quizzes; ''documentation'' = a knowledge space browsed freely.';
comment on column web.course.enrollment is 'How learners get in: ''public'' = anyone enrols themselves; ''invite'' = staff enrol or invite them; ''payment'' = bought as product_id, enrolled when the order is confirmed.';
comment on column web.course.visibility is 'Who sees the course: ''public'' = everyone; ''signed_in'' = signed-in visitors; ''members'' = enrolled learners only.';
comment on column web.course.product_id is 'Product that sells access to a paid course; confirming an order line of it enrols the buyer.';
comment on column web.course.owner_id is 'Person responsible for the course (its trainer).';
comment on column web.course.karma_on_completion is 'Karma points a learner earns on completing every published lesson of the course.';
comment on column web.course.is_published is 'Whether the course is shown on the site; an unpublished course is still being prepared.';
comment on column web.course.active is 'An inactive course cannot be enrolled in; it is kept with its enrolments.';

create table web.course_content (
  like core._base including all,
  course_id bigint not null references web.course on delete cascade,
  name      text not null,
  sequence  int not null default 10,
  is_section boolean not null default false,
  kind      text not null default 'article' check (kind in ('article','video','document','infographic','slides','quiz','link')),
  body      text,
  url       text,
  attachment_id bigint references core.attachment,
  duration_minutes numeric,
  quiz      jsonb not null default '[]',
  quiz_karma int[] not null default '{10,7,5,3}',
  is_preview boolean not null default false,
  is_published boolean not null default true
);
comment on table web.course_content is 'A lesson of a course. quiz = [{question, answers:[{text, correct, comment}]}]; quiz_karma = karma for passing at attempt 1, 2, 3, later.';
comment on column web.course_content.is_preview is 'Visible to visitors who have not enrolled. [label: Free preview]';
comment on column web.course_content.is_section is 'Not a lesson: a heading grouping the lessons after it. [label: Section heading]';
comment on column web.course_content.course_id is 'Course the lesson belongs to; deleted with it.';
comment on column web.course_content.name is 'Title of the lesson or section heading.';
comment on column web.course_content.sequence is 'Order within the course (lowest first).';
comment on column web.course_content.kind is 'What the lesson is: ''article'' (its body), ''video'' or ''link'' (its url), ''document'', ''infographic'' or ''slides'' (an attachment or url), ''quiz'' (its quiz).';
comment on column web.course_content.body is 'HTML text of an article lesson.';
comment on column web.course_content.url is 'Address of an external video, page or document.';
comment on column web.course_content.attachment_id is 'Uploaded file of a document, infographic or slides lesson.';
comment on column web.course_content.duration_minutes is 'Time the lesson takes, in minutes, shown to learners.';
comment on column web.course_content.quiz is 'Questions of a quiz lesson: a list of {question, answers}, each answer {text, correct, comment}; passing needs every question answered right.';
comment on column web.course_content.quiz_karma is 'Karma earned for passing the quiz at the first, second, third and any later attempt (default 10, 7, 5, 3).';
comment on column web.course_content.is_published is 'Whether learners see the lesson; only published lessons count towards completion.';

create table web.enrollment (
  like core._base including all,
  course_id  bigint not null references web.course on delete cascade,
  party_id bigint not null references core.party on delete cascade,
  status     text not null default 'joined' check (status in ('invited','joined','ongoing','completed')),
  completion_percent smallint not null default 0,
  completed_at timestamptz,
  sales_order_line_id bigint references sales.sales_order_line,
  unique (course_id, party_id)
);
comment on table web.enrollment is 'A learner''s membership and progress in a course.';
comment on column web.enrollment.completion_percent is 'Share of published lessons completed (server computed).';
comment on column web.enrollment.course_id is 'Course enrolled in; deleted with it.';
comment on column web.enrollment.party_id is 'Learner; one enrolment per course and learner.';
comment on column web.enrollment.status is '''invited'' = asked to join, not yet in; ''joined'' = enrolled, nothing completed; ''ongoing'' = some lessons completed; ''completed'' = every published lesson done. Moved along by web.content_complete.';
comment on column web.enrollment.completed_at is 'When the last lesson was completed; NULL until then.';
comment on column web.enrollment.sales_order_line_id is 'Order line that bought a paid course; NULL for free or invited enrolments.';

create table web.content_progress (
  content_id bigint not null references web.course_content on delete cascade,
  party_id bigint not null references core.party on delete cascade,
  completed_at timestamptz,
  quiz_attempts int not null default 0,
  vote       smallint check (vote in (-1, 1)),
  primary key (content_id, party_id)
);
comment on table web.content_progress is 'A learner''s progress on one lesson.';
comment on column web.content_progress.content_id is 'Lesson the progress is on.';
comment on column web.content_progress.party_id is 'Learner.';
comment on column web.content_progress.completed_at is 'When the learner completed the lesson (passed its quiz); NULL = not yet.';
comment on column web.content_progress.quiz_attempts is 'Number of quiz attempts made before passing; decides the karma earned.';
comment on column web.content_progress.vote is 'Learner''s rating of the lesson: 1 = useful, -1 = not; NULL = no vote.';
alter table hr.resume_line add foreign key (course_id) references web.course on delete set null;

-- surveys ------------------------------------------------------------------
create table web.survey (
  like core._base including all,
  title    text not null,
  kind     text not null default 'survey' check (kind in ('survey','assessment','live_session','custom')),
  description text,
  access   text not null default 'public' check (access in ('public','token')),
  requires_login boolean not null default false,
  scoring  text not null default 'none' check (scoring in ('none','with_answers','without_answers')),
  pass_percent numeric not null default 80,
  time_limit_minutes numeric,
  attempts_limit int,
  is_certification boolean not null default false,
  certification_template text,
  access_token text not null unique default encode(gen_random_bytes(12), 'hex'),
  owner_id bigint default core.uid() references core.app_user,
  company_id bigint references core.company,
  active   boolean not null default true
);
comment on table web.survey is 'Questionnaire: survey, scored assessment / certification or live quiz.';
comment on column web.survey.access_token is 'Secret of the link of a survey with access token; never returned by the API (web.survey_link gives it to those who may change the survey).';
comment on column web.survey.title is 'Title shown to participants.';
comment on column web.survey.kind is '''survey'' = opinions, not scored; ''assessment'' = scored, with a pass mark and optionally a certificate; ''live_session'' = a quiz answered together, question by question; ''custom'' = any other use.';
comment on column web.survey.description is 'Introduction shown before the questions.';
comment on column web.survey.access is '''public'' = anyone who reaches the survey may answer; ''token'' = only those who hold the link that carries the survey''s access token (web.survey_link) or an invitation (web.survey_invite).';
comment on column web.survey.requires_login is 'Whether participants must be signed in to answer, so that responses are tied to their party.';
comment on column web.survey.scoring is '''none'' = answers are not scored; ''with_answers'' = scored and the correct answers are shown afterwards; ''without_answers'' = scored, only the result is shown.';
comment on column web.survey.pass_percent is 'Minimum score to pass a scored survey, in percent (0-100).';
comment on column web.survey.time_limit_minutes is 'Time allowed from starting to submitting, in minutes; a later submission is refused. NULL = no limit.';
comment on column web.survey.attempts_limit is 'Maximum number of responses one participant may submit; NULL = unlimited.';
comment on column web.survey.is_certification is 'Whether passing earns the participant a certificate.';
comment on column web.survey.certification_template is 'Code of the document template the certificate is printed with (certificate-default); NULL = the standard one.';
comment on column web.survey.owner_id is 'User responsible for the survey; the one who created it by default.';
comment on column web.survey.company_id is 'Company the survey belongs to; NULL = shared by every company.';
comment on column web.survey.active is 'An inactive survey takes no more responses; it is kept with its results.';

create table web.survey_question (
  like core._base including all,
  survey_id bigint not null references web.survey on delete cascade,
  sequence  int not null default 10,
  is_page   boolean not null default false,
  title     text not null,
  description text,
  kind      text not null default 'text' check (kind in ('text','long_text','number','date','datetime','single_choice','multiple_choice','matrix','scale')),
  options   jsonb not null default '[]',
  matrix_rows jsonb not null default '[]',
  is_required boolean not null default false,
  correct_answer text,
  score     numeric not null default 0,
  show_if   jsonb
);
comment on table web.survey_question is 'Question (or page break) of a survey. options = [{key, label, score, correct}] for choice questions; show_if = {question_id, option_key} for conditional display.';
comment on column web.survey_question.is_page is 'Not a question: starts a new page of the survey. [label: Page break]';
comment on column web.survey_question.survey_id is 'Survey the question is in; deleted with it.';
comment on column web.survey_question.sequence is 'Order in the survey (lowest first).';
comment on column web.survey_question.title is 'The question as it is asked.';
comment on column web.survey_question.description is 'Help text shown under the question.';
comment on column web.survey_question.kind is 'Type of answer: ''text'' (one line), ''long_text'', ''number'', ''date'', ''datetime'', ''single_choice'' (one option), ''multiple_choice'' (several options), ''matrix'' (one option per row), ''scale'' (a rating).';
comment on column web.survey_question.options is 'Choices of a choice, matrix or scale question: a list of {key, label, score, correct}; score counts towards a scored survey when the option is chosen.';
comment on column web.survey_question.matrix_rows is 'Rows of a matrix question, a list of {key, label}, each answered with one of the options.';
comment on column web.survey_question.is_required is 'Whether an answer is needed to submit (unless show_if hides the question).';
comment on column web.survey_question.correct_answer is 'Expected answer of a scored text, number or date question, compared ignoring case and surrounding spaces; NULL = not scored.';
comment on column web.survey_question.score is 'Points a correct answer to a non-choice question earns in a scored survey; choice questions score through their options.';
comment on column web.survey_question.show_if is 'Condition to show the question: {question_id, option_key} = only when that option was chosen in that earlier question; NULL = always shown.';

create table web.survey_response (
  like core._base including all,
  survey_id  bigint not null references web.survey on delete cascade,
  party_id bigint references core.party,
  email      citext,
  token      text not null unique default encode(gen_random_bytes(12), 'hex'),
  state      text not null default 'new' check (state in ('new','in_progress','done')),
  answers    jsonb not null default '{}',
  score_percent numeric,
  passed     boolean,
  started_at timestamptz,
  ended_at   timestamptz,
  entity     text,
  entity_id  bigint
);
comment on table web.survey_response is 'One participant''s answers: answers = {"<question_id>": value | [option keys] | {row: option}}. Scored on submission. entity links the response to e.g. an applicant or an event registration.';
comment on column web.survey_response.state is '[action-only] new -> in_progress -> done (web.survey_submit).';
comment on column web.survey_response.token is 'Secret the participant answers with (web.survey_submit); never returned by the API (web.survey_invite returns it once).';
comment on column web.survey_response.survey_id is 'Survey answered; deleted with it.';
comment on column web.survey_response.party_id is 'Participant, when known (the invited party or the signed-in user); NULL = anonymous.';
comment on column web.survey_response.email is 'E-mail address the invitation was sent to.';
comment on column web.survey_response.answers is 'Answers by question id: a value, a list of option keys, or {row: option} for a matrix. Set on submission.';
comment on column web.survey_response.score_percent is 'Score as a percentage of the points available, for scored surveys; set on submission. NULL = not scored.';
comment on column web.survey_response.passed is 'Whether the score reached the survey''s pass_percent; NULL for unscored surveys or before submission.';
comment on column web.survey_response.started_at is 'When the participant started answering; the time limit counts from here.';
comment on column web.survey_response.ended_at is 'When the answers were submitted.';
comment on column web.survey_response.entity is 'Table of the record the response is attached to (hr.applicant, marketing.event_registration); NULL = none.';
comment on column web.survey_response.entity_id is 'Row of that table.';

create view web.survey_answer with (security_invoker = true) as
  select r.id as response_id, r.survey_id, q.id as question_id, q.title as question, q.kind, r.party_id, a.value as answer
    from web.survey_response r
    join web.survey_question q on q.survey_id = r.survey_id and not q.is_page
    left join lateral (select r.answers -> q.id::text as value) a on true
   where r.state = 'done';
comment on view web.survey_answer is 'Completed survey answers unpivoted to one row per response and question, for analysis.';

-- gamification ----------------------------------------------------------
create table web.badge (
  like core._base including all,
  name     text not null,
  description text,
  level    text check (level in ('bronze','silver','gold')),
  grantable_by text not null default 'everyone' check (grantable_by in ('everyone','managers','nobody')),
  monthly_limit int,
  active   boolean not null default true
);
comment on table web.badge is 'Recognition badge users can earn or be granted.';
comment on column web.badge.name is 'Name of the badge.';
comment on column web.badge.description is 'What the badge recognises.';
comment on column web.badge.level is 'Rank of the badge: ''bronze'', ''silver'' or ''gold''; NULL = unranked.';
comment on column web.badge.grantable_by is 'Who may award it: ''everyone'' = any user; ''managers'' = users with web write access; ''nobody'' = only earned through challenges.';
comment on column web.badge.monthly_limit is 'How many times one user may award this badge per month; NULL = no limit.';
comment on column web.badge.active is 'An inactive badge can no longer be awarded; past awards stay.';

create table web.badge_award (
  like core._base including all,
  badge_id  bigint not null references web.badge on delete cascade,
  user_id   bigint not null references core.app_user on delete cascade,
  sender_id bigint default core.uid() references core.app_user,
  comment   text
);
comment on table web.badge_award is 'A badge given to a user.';
comment on column web.badge_award.badge_id is 'Badge given; the award goes with it.';
comment on column web.badge_award.user_id is 'User who received the badge.';
comment on column web.badge_award.sender_id is 'User who awarded it (the current user by default); NULL when it was won through a challenge.';
comment on column web.badge_award.comment is 'Why the badge was given, shown with the award.';

create table web.karma_log (
  id       bigint generated always as identity primary key,
  user_id  bigint not null references core.app_user on delete cascade,
  at       timestamptz not null default now(),
  delta    int not null,
  reason   text,
  entity   text,
  entity_id bigint
);
comment on table web.karma_log is 'Ledger of karma points gained or lost by a user; a user''s karma is the sum (view web.user_karma). Ranks are core.lookup rows (scope web.karma_rank, extra.min_karma).';
comment on column web.karma_log.user_id is 'User whose karma changed.';
comment on column web.karma_log.at is 'When the points were gained or lost.';
comment on column web.karma_log.delta is 'Points gained (positive) or lost (negative).';
comment on column web.karma_log.reason is 'What earned or cost the points (forum vote, answer accepted, e-learning).';
comment on column web.karma_log.entity is 'Table of the record that caused it (web.forum_post, web.course_content); NULL = none.';
comment on column web.karma_log.entity_id is 'Row of that table.';
create index on web.karma_log (user_id);

create view web.user_karma with (security_invoker = true) as
  select user_id, sum(delta)::int as karma from web.karma_log group by user_id;
comment on view web.user_karma is 'Current karma per user.';

create table web.challenge (
  like core._base including all,
  name     text not null,
  period   text not null default 'once' check (period in ('once','daily','weekly','monthly','yearly')),
  valid    daterange not null default '(,)',
  state    text not null default 'draft' check (state in ('draft','in_progress','done')),
  user_ids bigint[] not null default '{}',
  goals    jsonb not null default '[]',
  reward_badge_id bigint references web.badge,
  owner_id bigint references core.app_user
);
comment on table web.challenge is 'Set of measurable goals for a group of users over a period. goals = [{key, label, query, target, higher_is_better}].';
comment on column web.challenge.name is 'Name of the challenge.';
comment on column web.challenge.period is 'How often the goals start over: ''once'' = one goal over the whole validity; ''daily'', ''weekly'', ''monthly'', ''yearly'' = a new goal each period.';
comment on column web.challenge.valid is 'Dates the challenge runs between; open-ended by default.';
comment on column web.challenge.state is '''draft'' = being set up, no goals yet; ''in_progress'' = goals exist and are measured; ''done'' = over, rewards given.';
comment on column web.challenge.user_ids is 'Users taking part; each gets one goal per goal definition and period.';
comment on column web.challenge.goals is 'Goal definitions, a list of {key, label, query, target, higher_is_better}: query is SQL returning the user''s figure (:user = their id), target the value to reach.';
comment on column web.challenge.reward_badge_id is 'Badge awarded to the users who reach every goal.';
comment on column web.challenge.owner_id is 'User running the challenge.';

create table web.goal (
  like core._base including all,
  challenge_id bigint not null references web.challenge on delete cascade,
  user_id   bigint not null references core.app_user on delete cascade,
  goal_key  text not null,
  period    daterange not null,
  target    numeric not null,
  current   numeric not null default 0,
  state     text not null default 'in_progress' check (state in ('in_progress','reached','failed','cancelled'))
);
comment on table web.goal is 'One user''s progress towards one goal of a challenge for one period.';
comment on column web.goal.challenge_id is 'Challenge the goal belongs to; deleted with it.';
comment on column web.goal.user_id is 'User the goal is measured for.';
comment on column web.goal.goal_key is 'Key of the goal definition in the challenge''s goals.';
comment on column web.goal.period is 'Dates this goal is measured between (one goal per challenge period).';
comment on column web.goal.target is 'Value to reach, from the goal definition.';
comment on column web.goal.current is 'Latest measured value of the goal''s query for the user.';
comment on column web.goal.state is '''in_progress'' = being measured; ''reached'' = target met; ''failed'' = period over without reaching it; ''cancelled'' = dropped.';

-- =====================================================================
create function web.add_karma(p_user_id bigint, p_delta int, p_reason text, p_entity text default null, p_entity_id bigint default null)
returns void language sql security definer set search_path = web, core, pg_temp as $$
  insert into web.karma_log (user_id, delta, reason, entity, entity_id) select p_user_id, p_delta, p_reason, p_entity, p_entity_id where p_delta <> 0
$$;

create function web.cart_add(p_site_id bigint, p_variant_id bigint, p_quantity numeric default 1, p_party_id bigint default null, p_visitor_token text default null)
returns bigint language plpgsql security definer set search_path = web, sales, catalog, core, pg_temp set app.action = 'on' as $$
declare s web.site; v_visitor bigint; v_party bigint; v_order bigint; v_line bigint;
begin
  select * into s from web.site where id = p_site_id and active;
  if not found then perform core.fail('not_found', 'site not found'); end if;
  if not exists (select 1 from catalog.variant v join catalog.product p on p.id = v.product_id where v.id = p_variant_id and v.active and p.is_published and p.can_sell) then
    perform core.fail('product_unavailable', 'this product is not for sale online');
  end if;
  select id, party_id into v_visitor, v_party from web.visitor where token = p_visitor_token;
  if p_party_id is not null and p_party_id is distinct from core.my_party_id() then
    perform core.require('sales', 'write');  -- only staff may fill someone else's cart
  end if;
  v_party := coalesce(p_party_id, core.my_party_id(), v_party);
  if v_party is null then
    -- anonymous carts are held on a shared "public" party until checkout identifies the customer
    select party_id into v_party from core.app_user where kind = 'public' and company_id = s.company_id order by id limit 1;
    if v_party is null then perform core.fail('no_public_user', 'no public user exists for anonymous carts'); end if;
  end if;
  select id into v_order from sales.sales_order
   where site_id = s.id and state = 'draft' and ((v_visitor is not null and visitor_id = v_visitor) or (v_visitor is null and party_id = v_party))
   order by id desc limit 1;
  if v_order is null then
    insert into sales.sales_order (company_id, party_id, site_id, visitor_id, team_id, owner_id, warehouse_id,
                                  price_list_id)
    values (s.company_id, v_party, s.id, v_visitor, s.team_id, s.owner_id, s.warehouse_id, s.price_list_ids[1]) returning id into v_order;
  end if;
  select id into v_line from sales.sales_order_line where order_id = v_order and variant_id = p_variant_id and not is_reward and not is_delivery limit 1;
  if v_line is not null then
    if (select quantity + p_quantity from sales.sales_order_line where id = v_line) <= 0 then
      delete from sales.sales_order_line where id = v_line;
    else
      update sales.sales_order_line set quantity = quantity + p_quantity, unit_price = null where id = v_line;
    end if;
  elsif p_quantity > 0 then
    insert into sales.sales_order_line (order_id, variant_id, quantity) values (v_order, p_variant_id, p_quantity);
  end if;
  return v_order;
end $$;
comment on function web.cart_add(bigint, bigint, numeric, bigint, text) is '@action Add a quantity of a published variant to the shopper''s cart on a site (negative quantity removes). The cart is the draft sales order of the signed-in party or of the anonymous visitor token; it is created on first use. Returns the cart (sales order) id.';

create function web.on_transaction_done(p_entity_id bigint, p_payload jsonb) returns void language plpgsql as $$
begin
  -- an online payment for a cart confirms the order
  if exists (select 1 from accounting.payment_transaction t where t.id = (p_payload ->> 'transaction_id')::bigint and t.entity = 'sales.sales_order') then
    perform core.trust_begin(); perform sales.order_confirm(p_entity_id) from sales.sales_order where id = p_entity_id and state in ('draft','sent'); perform core.trust_end();
  end if;
end $$;
insert into core.hook (topic, handler) values ('accounting.payment_transaction.done', 'web.on_transaction_done');

create function web.forum_vote(p_post_id bigint, p_vote int) returns int language plpgsql as $$
declare p web.forum_post; f web.forum; v_old int; v_karma int; v_score int;
begin
  perform core.require('web', 'read');
  select * into p from web.forum_post where id = p_post_id for update;
  if not found then perform core.fail('not_found', 'post not found'); end if;
  if p.author_id = core.uid() then perform core.fail('vote_own_post', 'you cannot vote on your own post'); end if;
  if p_vote not in (-1, 0, 1) then perform core.fail('vote_invalid', 'vote must be -1, 0 or 1'); end if;
  select * into f from web.forum where id = p.forum_id;
  select coalesce((select karma from web.user_karma where user_id = core.uid()), 0) into v_karma;
  if p_vote <> 0 and v_karma < (f.karma_rules ->> case when p_vote = 1 then 'upvote' else 'downvote' end)::int then
    perform core.fail('karma_insufficient', format('%s karma needed to vote, you have %s', f.karma_rules ->> case when p_vote = 1 then 'upvote' else 'downvote' end, v_karma));
  end if;
  select vote into v_old from web.forum_vote where post_id = p.id and user_id = core.uid();
  if p_vote = 0 then delete from web.forum_vote where post_id = p.id and user_id = core.uid();
  else
    insert into web.forum_vote (post_id, user_id, vote) values (p.id, core.uid(), p_vote)
    on conflict (post_id, user_id) do update set vote = excluded.vote;
  end if;
  perform web.add_karma(p.author_id,
     case p_vote when 1 then (f.karma_rules ->> 'gain_upvote')::int when -1 then (f.karma_rules ->> 'loss_downvote')::int else 0 end
   - case coalesce(v_old, 0) when 1 then (f.karma_rules ->> 'gain_upvote')::int when -1 then (f.karma_rules ->> 'loss_downvote')::int else 0 end,
     'forum vote', 'web.forum_post', p.id);
  update web.forum_post set vote_score = coalesce((select sum(vote) from web.forum_vote where post_id = p.id), 0) where id = p.id returning vote_score into v_score;
  return v_score;
end $$;
comment on function web.forum_vote(bigint, int) is '@action Vote on a forum post as the current user: 1 = up, -1 = down, 0 = remove vote. Needs enough karma; adjusts the author''s karma. Returns the post''s new score.';

create function web.forum_accept_answer(p_post_id bigint) returns void language plpgsql as $$
declare a web.forum_post; q web.forum_post; f web.forum;
begin
  select * into a from web.forum_post where id = p_post_id;
  select * into q from web.forum_post where id = a.parent_id;
  if q.id is null then perform core.fail('not_an_answer', 'only answers can be accepted'); end if;
  if q.author_id is distinct from core.uid() then perform core.require('web', 'write'); end if;
  select * into f from web.forum where id = q.forum_id;
  update web.forum_post set is_accepted = false where parent_id = q.id and is_accepted;
  update web.forum_post set is_accepted = true where id = a.id;
  perform web.add_karma(a.author_id, (f.karma_rules ->> 'gain_accept')::int, 'answer accepted', 'web.forum_post', a.id);
end $$;
comment on function web.forum_accept_answer(bigint) is '@action Mark an answer as the accepted one (question author or moderator); rewards the answer''s author with karma.';

create function web.course_enroll(p_course_id bigint, p_party_id bigint default null) returns bigint language plpgsql as $$
declare c web.course; v_party bigint := coalesce(p_party_id, core.my_party_id()); v_id bigint;
begin
  select * into c from web.course where id = p_course_id and active;
  if not found then perform core.fail('not_found', 'course not found'); end if;
  if p_party_id is not null and p_party_id is distinct from core.my_party_id() then perform core.require('web', 'write'); end if;
  if c.enrollment <> 'public' and core.perm_scope('web', 'write') is null and not core.is_maintenance() then
    perform core.fail('enrollment_restricted', format('this course requires %s', case c.enrollment when 'payment' then 'buying it' else 'an invitation' end));
  end if;
  insert into web.enrollment (course_id, party_id) values (c.id, v_party)
  on conflict (course_id, party_id) do update set status = case when web.enrollment.status = 'invited' then 'joined' else web.enrollment.status end
  returning id into v_id;
  return v_id;
end $$;
comment on function web.course_enroll(bigint, bigint) is '@action Enroll a party (default: yourself) in a course. Public courses are open to all; invite-only and paid courses need staff rights or a purchase. Returns the enrollment id.';

create function web.content_complete(p_content_id bigint, p_quiz_answers jsonb default null, p_party_id bigint default null) returns jsonb
language plpgsql as $$
declare ct web.course_content; c web.course; v_party bigint := coalesce(p_party_id, core.my_party_id()); v_pct int; v_ok boolean := true; v_attempts int; v_karma int := 0; v_user bigint; e web.enrollment;
begin
  if p_party_id is not null and p_party_id is distinct from core.my_party_id() then perform core.require('web', 'write'); end if;
  select * into ct from web.course_content where id = p_content_id;
  if not found then perform core.fail('not_found', 'lesson not found'); end if;
  select * into c from web.course where id = ct.course_id;
  select * into e from web.enrollment where course_id = c.id and party_id = v_party;
  if e.id is null then perform core.fail('not_enrolled', 'enroll in the course first', 'Call web.course_enroll.'); end if;
  insert into web.content_progress (content_id, party_id) values (ct.id, v_party) on conflict do nothing;
  select id into v_user from core.app_user where party_id = v_party limit 1;
  if jsonb_array_length(ct.quiz) > 0 then
    -- p_quiz_answers = [index of chosen answer per question]
    select bool_and(coalesce((q.value -> 'answers' -> (p_quiz_answers ->> (q.ord - 1)::int)::int ->> 'correct')::boolean, false)) into v_ok
      from jsonb_array_elements(ct.quiz) with ordinality q(value, ord);
    update web.content_progress set quiz_attempts = quiz_attempts + 1 where content_id = ct.id and party_id = v_party and completed_at is null
    returning quiz_attempts into v_attempts;
    if not coalesce(v_ok, false) then return jsonb_build_object('passed', false, 'attempts', v_attempts); end if;
    v_karma := ct.quiz_karma[least(coalesce(v_attempts, 4), cardinality(ct.quiz_karma))];
  end if;
  update web.content_progress set completed_at = coalesce(completed_at, now()) where content_id = ct.id and party_id = v_party;
  select round(100.0 * count(*) filter (where p.completed_at is not null) / nullif(count(*), 0)) into v_pct
    from web.course_content x left join web.content_progress p on p.content_id = x.id and p.party_id = v_party
   where x.course_id = c.id and x.is_published and not x.is_section;
  update web.enrollment set completion_percent = coalesce(v_pct, 0),
         status = case when v_pct >= 100 then 'completed' else 'ongoing' end,
         completed_at = case when v_pct >= 100 then coalesce(completed_at, now()) end
   where id = e.id;
  if v_pct >= 100 and e.status <> 'completed' then
    v_karma := v_karma + c.karma_on_completion;
    perform core.emit('web.course.completed', 'web.enrollment', e.id, jsonb_build_object('course_id', c.id, 'party_id', v_party));
  end if;
  if v_user is not null then perform web.add_karma(v_user, v_karma, 'e-learning', 'web.course_content', ct.id); end if;
  return jsonb_build_object('passed', true, 'completion_percent', v_pct, 'karma', v_karma);
end $$;
comment on function web.content_complete(bigint, jsonb, bigint) is '@action Mark a lesson as completed for a learner. For quiz lessons pass p_quiz_answers = [chosen answer index per question]; a wrong answer returns {passed:false} and counts an attempt. Updates course completion and karma. Returns {passed, completion_percent, karma}.';

create function web.survey_submit(p_response_token text, p_answers jsonb) returns jsonb language plpgsql security definer set search_path = web, core, pg_temp set app.action = 'on' as $$
declare r web.survey_response; s web.survey; q record; v_total numeric := 0; v_score numeric := 0; v_ans jsonb; v_missing text;
begin
  select * into r from web.survey_response where token = p_response_token for update;
  if not found then perform core.fail('not_found', 'survey response not found'); end if;
  if r.state = 'done' then perform core.fail('survey_done', 'this response was already submitted'); end if;
  select * into s from web.survey where id = r.survey_id;
  if s.time_limit_minutes is not null and r.started_at is not null and now() > r.started_at + make_interval(mins => s.time_limit_minutes::int) + interval '30 seconds' then
    perform core.fail('survey_timeout', 'the time limit has passed');
  end if;
  for q in select * from web.survey_question where survey_id = s.id and not is_page order by sequence, id loop
    v_ans := p_answers -> q.id::text;
    if q.is_required and (v_ans is null or v_ans in ('null', '""', '[]'))
       and (q.show_if is null or p_answers -> (q.show_if ->> 'question_id') @> to_jsonb(q.show_if ->> 'option_key') or p_answers ->> (q.show_if ->> 'question_id') = q.show_if ->> 'option_key') then
      v_missing := q.title; exit;
    end if;
    if s.scoring <> 'none' then
      if q.kind in ('single_choice','multiple_choice') then
        v_total := v_total + coalesce((select sum(greatest((o ->> 'score')::numeric, 0)) from jsonb_array_elements(q.options) o), 0);
        v_score := v_score + coalesce((select sum((o ->> 'score')::numeric) from jsonb_array_elements(q.options) o
                                        where case jsonb_typeof(v_ans) when 'array' then v_ans ? (o ->> 'key') else v_ans #>> '{}' = o ->> 'key' end), 0);
      elsif q.correct_answer is not null then
        v_total := v_total + q.score;
        if lower(trim(v_ans #>> '{}')) = lower(trim(q.correct_answer)) then v_score := v_score + q.score; end if;
      end if;
    end if;
  end loop;
  if v_missing is not null then perform core.fail('answer_required', format('question "%s" must be answered', v_missing)); end if;
  update web.survey_response set answers = p_answers, state = 'done', ended_at = now(), started_at = coalesce(started_at, now()),
         score_percent = case when s.scoring <> 'none' and v_total > 0 then round(v_score / v_total * 100, 2) end,
         passed = case when s.scoring <> 'none' and v_total > 0 then v_score / v_total * 100 >= s.pass_percent end
   where id = r.id returning * into r;
  perform core.emit('web.survey_response.done', 'web.survey_response', r.id, jsonb_build_object('survey_id', s.id, 'score_percent', r.score_percent, 'passed', r.passed));
  return jsonb_build_object('score_percent', r.score_percent, 'passed', r.passed);
end $$;
comment on function web.survey_submit(text, jsonb) is '@action Submit the answers of a survey response identified by its token: answers = {"<question_id>": value | [option keys]}. Validates required questions and the time limit, computes the score and pass/fail for scored surveys. Returns {score_percent, passed}.';

create function web.survey_invite(p_survey_id bigint, p_email text default null, p_party_id bigint default null, p_entity text default null, p_entity_id bigint default null)
returns jsonb language plpgsql set app.action = 'on' as $$
declare r web.survey_response;
begin
  perform core.require_row('web.survey', p_survey_id, 'write');
  insert into web.survey_response (survey_id, email, party_id, entity, entity_id) values (p_survey_id, p_email, p_party_id, p_entity, p_entity_id) returning * into r;
  return jsonb_build_object('response_id', r.id, 'token', r.token);
end $$;
comment on function web.survey_invite(bigint, text, bigint, text, bigint) is '@action Open a response to a survey for one participant (an e-mail address, a party, optionally linked to a record such as an applicant). Returns {response_id, token}: the token, which the participant answers with (web.survey_submit), is given here only.';

create function web.survey_link(p_survey_id bigint) returns text language plpgsql set app.action = 'on' as $$
begin
  perform core.require_row('web.survey', p_survey_id, 'write');
  return (select access_token from web.survey where id = p_survey_id);
end $$;
comment on function web.survey_link(bigint) is '@action The access token of a survey, for the link of a survey with access token. For those who may change the survey.';

-- content lifecycle --------------------------------------------------------
create function web.page_publish(p_page_id bigint, p_at timestamptz default null, p_note text default null) returns bigint
language plpgsql set app.action = 'on' as $$
declare pg web.page; v_ver bigint; v_n int;
begin
  perform core.require('web', 'write');
  select * into pg from web.page where id = p_page_id for update;
  if not found then perform core.fail('not_found', 'page not found'); end if;
  -- freeze the draft as the next version and point the public site at it
  select coalesce(max(number), 0) + 1 into v_n from web.page_version where page_id = pg.id;
  insert into web.page_version (page_id, number, content, seo, name, note)
  values (pg.id, v_n, pg.content, pg.seo, pg.name, p_note) returning id into v_ver;
  update web.page set published_version_id = v_ver, is_published = true, publish_at = p_at where id = pg.id;
  perform core.emit('web.page.published', 'web.page', pg.id, jsonb_build_object('version', v_n, 'publish_at', p_at));
  return v_ver;
end $$;
comment on function web.page_publish(bigint, timestamptz, text) is '@action Publish the page''s current draft: freezes it as a new version and makes it what visitors see — at p_at when given (scheduled publishing), at once otherwise. Later draft edits stay invisible until the next publish. Returns the version id.';

create function web.page_unpublish(p_page_id bigint) returns void language plpgsql set app.action = 'on' as $$
begin
  perform core.require('web', 'write');
  update web.page set is_published = false where id = p_page_id;
  if not found then perform core.fail('not_found', 'page not found'); end if;
  perform core.emit('web.page.unpublished', 'web.page', p_page_id, '{}');
end $$;
comment on function web.page_unpublish(bigint) is '@action Take a page offline. Its versions and draft are kept. [when is_published in (true)]';

create function web.page_restore(p_version_id bigint) returns void language plpgsql set app.action = 'on' as $$
declare v web.page_version;
begin
  perform core.require('web', 'write');
  select * into v from web.page_version where id = p_version_id;
  if not found then perform core.fail('not_found', 'version not found'); end if;
  update web.page set content = v.content, seo = v.seo, name = v.name where id = v.page_id;
end $$;
comment on function web.page_restore(bigint) is '@action Copy a frozen version back into the page''s draft (the published version is untouched until the next publish).';

create view web.live_page with (security_invoker = true) as
  select p.id, p.site_id, p.url, p.lang, p.translation_of_id, p.kind, p.visibility, p.is_homepage, p.parent_id,
         v.name, v.content, v.seo, v.number as version
    from web.page p join web.page_version v on v.id = p.published_version_id
   where p.is_published and coalesce(p.publish_at, now()) <= now();
comment on view web.live_page is 'What the public site renders: only published pages, only their frozen content, only once their scheduled publish_at has passed.';

-- visitor tracking ----------------------------------------------------------
create function web.visitor_party() returns bigint language sql stable security definer set search_path = core, pg_temp as $$
  select case when (select kind from core.app_user where id = core.uid()) = 'public' then null else core.my_party_id() end
$$;
comment on function web.visitor_party() is 'The party a visit belongs to: the signed-in person''s, or none for the anonymous shoppers that all share the public user (their carts are theirs by visitor token, never by party).';

create function web.visit(p_site_id bigint, p_url text, p_visitor_token text default null, p_page_id bigint default null,
                          p_product_id bigint default null, p_referrer text default null, p_lang text default null)
returns text language plpgsql security definer set search_path = web, core, pg_temp set app.action = 'on' as $$
declare v web.visitor; v_party bigint := web.visitor_party();
begin
  if not exists (select 1 from web.site where id = p_site_id and active) then perform core.fail('not_found', 'site not found'); end if;
  if length(coalesce(p_url, '')) between 1 and 2000 is not true then perform core.fail('bad_url', 'url must be 1 to 2000 characters'); end if;
  select * into v from web.visitor where token = p_visitor_token and site_id = p_site_id;
  if not found then
    insert into web.visitor (site_id, party_id, lang) values (p_site_id, v_party, p_lang) returning * into v;
  else
    update web.visitor set last_seen_at = now(), lang = coalesce(p_lang, lang),
           party_id = coalesce(party_id, v_party),
           visit_count = visit_count + case when last_seen_at < now() - interval '30 minutes' then 1 else 0 end
     where id = v.id;
  end if;
  insert into web.page_view (visitor_id, url, page_id, product_id, referrer) values (v.id, p_url, p_page_id, p_product_id, left(p_referrer, 2000));
  return v.token;
end $$;
comment on function web.visit(bigint, text, text, bigint, bigint, text, text) is '@action Record one page view (tracked with consent): finds or creates the visitor by token, counts a new visit after 30 idle minutes, and links the view to a page or product. Returns the visitor token for the browser to keep.';

-- checkout -----------------------------------------------------------------
create function web.cart_checkout(p_order_id bigint, p_email text, p_name text default null, p_phone text default null,
                                  p_street text default null, p_zip text default null, p_city text default null,
                                  p_country_code text default null, p_visitor_token text default null)
returns bigint language plpgsql security definer set search_path = web, sales, core, pg_temp set app.action = 'on' as $$
declare o sales.sales_order; v_party bigint; v_country bigint;
begin
  select * into o from sales.sales_order where id = p_order_id for update;
  if not found or o.site_id is null then perform core.fail('not_found', 'cart not found'); end if;
  if o.state <> 'draft' then perform core.fail('cart_not_open', 'this cart was already checked out'); end if;
  if o.visitor_id is null and web.visitor_party() is null then perform core.fail('not_found', 'cart not found'); end if;   -- anonymous: the token is the only proof
  -- the shopper proves the cart is theirs: its visitor token, or being its signed-in party
  if (o.visitor_id is null or o.visitor_id is distinct from (select id from web.visitor where token = p_visitor_token))
     and o.party_id is distinct from core.my_party_id() and core.perm_scope('sales', 'write') is null then
    perform core.fail('not_found', 'cart not found');
  end if;
  if p_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then perform core.fail('email_invalid', 'not a valid e-mail address', null, 'email'); end if;
  select id into v_country from core.country where code = upper(p_country_code);
  -- find or create the customer: one party per e-mail address and company
  select id into v_party from core.party
   where email = p_email::citext and coalesce(company_id, o.company_id) = o.company_id and kind in ('person', 'company')
   order by id limit 1;
  if v_party is null then
    insert into core.party (name, kind, email, phone, street, zip, city, country_id, company_id, is_customer)
    values (coalesce(nullif(trim(p_name), ''), split_part(p_email, '@', 1)), 'person', p_email, p_phone, p_street, p_zip, p_city, v_country, o.company_id, true)
    returning id into v_party;
  else
    update core.party set phone = coalesce(phone, p_phone), street = coalesce(street, p_street), zip = coalesce(zip, p_zip),
           city = coalesce(city, p_city), country_id = coalesce(country_id, v_country), is_customer = true where id = v_party;
  end if;
  update sales.sales_order set party_id = v_party where id = o.id;
  update sales.sales_order_line set unit_price = null where order_id = o.id and not is_delivery and not is_reward;  -- reprice for the identified customer
  update web.visitor set party_id = coalesce(party_id, v_party) where id = o.visitor_id;
  perform core.emit('web.cart.checked_out', 'sales.sales_order', o.id, jsonb_build_object('party_id', v_party), o.company_id);
  return v_party;
end $$;
comment on function web.cart_checkout(bigint, text, text, text, text, text, text, text, text) is '@action Identify the customer of a shopping cart before payment: finds or creates the party by e-mail, moves the cart off the anonymous public party, completes the address and reprices the lines for that customer. The caller must hold the cart''s visitor token (or be its signed-in customer, or sales staff). Returns the party id. [when state in (draft)]';

create function web.cart_remind(p_idle interval default interval '4 hours') returns int language plpgsql set app.action = 'on' as $$
declare n int := 0; r record;
begin
  perform core.require('web', 'write');
  if not exists (select 1 from comms.template where code = 'web.cart_reminder') then return 0; end if;
  for r in select o.id from sales.sales_order o join core.party p on p.id = o.party_id
            where o.site_id is not null and o.state = 'draft' and o.cart_reminder_sent_at is null
              and o.updated_at <= now() - p_idle and o.updated_at > now() - interval '14 days'
              and p.email is not null
              and not exists (select 1 from core.app_user pu where pu.party_id = o.party_id and pu.kind = 'public')
              and exists (select 1 from sales.sales_order_line l where l.order_id = o.id) loop
    perform core.trust_begin(); perform comms.send_template('web.cart_reminder', r.id); perform core.trust_end();
    update sales.sales_order set cart_reminder_sent_at = now() where id = r.id;
    n := n + 1;
  end loop;
  return n;
end $$;
comment on function web.cart_remind(interval) is '@action Queue one reminder e-mail for each identified cart that has been idle for p_idle (default 4 hours) (never twice, never for anonymous carts, nothing without the web.cart_reminder template). Registered as a daily job. Returns the number of reminders queued.';
insert into core.job (name, command, schedule) values ('web.cart_remind', 'select web.cart_remind()', '1 day');

-- forum rules ---------------------------------------------------------------
create function web.forum_post_before() returns trigger language plpgsql as $$
declare f web.forum; v_karma int; v_need int;
begin
  -- staff and maintenance bypass the karma gate; the public earns the right to post
  if core.perm_scope('web', 'write') is not null or core.is_maintenance() then return new; end if;
  select * into f from web.forum where id = new.forum_id;
  select coalesce((select karma from web.user_karma where user_id = core.uid()), 0) into v_karma;
  v_need := (f.karma_rules ->> case when new.parent_id is null then 'ask' else 'answer' end)::int;
  if v_karma < coalesce(v_need, 0) then
    perform core.fail('karma_insufficient', format('%s karma needed to %s, you have %s', v_need,
                      case when new.parent_id is null then 'ask' else 'answer' end, v_karma));
  end if;
  return new;
end $$;
create trigger forum_post_before before insert on web.forum_post for each row execute function web.forum_post_before();

create domain web.forum_post_state as text check (value in ('active', 'closed', 'offensive', 'flagged'));
comment on domain web.forum_post_state is 'The states a moderator can put a forum post in.';

create function web.forum_post_moderate(p_post_id bigint, p_state web.forum_post_state, p_reason text default null) returns void
language plpgsql set app.action = 'on' as $$
declare p web.forum_post; f web.forum; v_karma int; v_need int;
begin
  select * into p from web.forum_post where id = p_post_id for update;
  if not found then perform core.fail('not_found', 'post not found'); end if;
  select * into f from web.forum where id = p.forum_id;
  if core.perm_scope('web', 'write') is null then
    select coalesce((select karma from web.user_karma where user_id = core.uid()), 0) into v_karma;
    v_need := (f.karma_rules ->> case when p_state = 'closed' and p.author_id = core.uid() then 'ask' else 'moderate' end)::int;
    if p_state = 'closed' and p.author_id <> core.uid() then v_need := (f.karma_rules ->> 'close_others')::int; end if;
    if v_karma < coalesce(v_need, 0) then
      perform core.fail('karma_insufficient', format('%s karma needed, you have %s', v_need, v_karma));
    end if;
  end if;
  update web.forum_post set state = p_state, closed_reason = case when p_state in ('closed', 'offensive') then coalesce(p_reason, closed_reason) end
   where id = p.id;
  perform core.emit('web.forum_post.' || p_state, 'web.forum_post', p.id, jsonb_build_object('reason', p_reason));
end $$;
comment on function web.forum_post_moderate(bigint, web.forum_post_state, text) is '@action Close, flag, mark offensive or reopen a forum post. Staff may always; community members need the forum''s close_others / moderate karma (authors may close their own at the ask threshold). [when state in (active, pending, closed, flagged)]';

create view web.shop_product with (security_invoker = true) as
  select p.id as product_id, p.name, p.web_slug, p.web_description, p.sales_price, p.ribbon, p.company_id,
         (select array_agg(category_id) from web.shop_category_product c where c.product_id = p.id) as shop_category_ids,
         (select jsonb_agg(jsonb_build_object('variant_id', v.id, 'sku', v.sku, 'combination', v.combination,
                                               'price', catalog.price(v.id), 'available', (select available from inventory.available(v.id)))
                           order by v.id) from catalog.variant v where v.product_id = p.id and v.active) as variants,
         (select round(avg(r.score), 2) from comms.rating r where r.entity = 'catalog.product' and r.entity_id = p.id and r.is_published) as rating,
         (select count(*) from comms.rating r where r.entity = 'catalog.product' and r.entity_id = p.id and r.is_published) as rating_count
    from catalog.product p where p.is_published and p.can_sell and p.active;
comment on view web.shop_product is 'Published products as the online shop shows them: variants with list price and availability, categories and review rating.';
