-- Whose everything is, now that a diary's people sign in (Accounts.roc): each their own entries,
-- recipes, weights, profile, and foods of their own. `owner` is a user's id (packages/auth's), or
-- 'me' in a diary with no sign-in, whose everything so far this makes. A food's is '' when it is
-- everyone's: the USDA's, and a packet's from Open Food Facts. Anywhere else '' is nobody's.
alter table entries add column owner text not null default '';
update entries set owner = 'me';
alter table recipes add column owner text not null default '';
update recipes set owner = 'me';
alter table foods add column owner text not null default '';
update foods set owner = 'me' where source in ('mine', 'recipe');

-- A barcode is one food's among everyone's, and one among each person's own.
drop index foods_by_barcode;
create unique index foods_by_barcode on foods (barcode, owner) where barcode is not null;
drop index entries_by_day;
create index entries_by_day on entries (owner, day, meal, id);
drop index entries_by_food;
create index entries_by_food on entries (owner, food_id);
create index recipes_by_owner on recipes (owner);

-- A profile each, made as they first sign in (`Store.welcome!`).
create table profiles (
	owner text primary key,
	sex text not null default 'unsaid',
	birth_year integer not null default 1990,
	height_cm real not null default 170,
	weight_kg real not null default 70,
	activity text not null default 'light',
	goal text not null default 'keep',
	kcal_target real not null default 0,
	timezone text not null default ''
);
insert into profiles (owner, sex, birth_year, height_cm, weight_kg, activity, goal, kcal_target, timezone)
	select 'me', sex, birth_year, height_cm, weight_kg, activity, goal, kcal_target, timezone from profile;
drop table profile;

-- Weights, one a day each.
create table weights_owned (
	owner text not null,
	day text not null,
	kg real not null check (kg > 0),
	primary key (owner, day)
);
insert into weights_owned (owner, day, kg) select 'me', day, kg from weights;
drop table weights;
alter table weights_owned rename to weights;
