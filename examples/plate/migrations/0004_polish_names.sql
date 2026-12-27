-- Foods and their portions, in Polish too: a food's Polish name (`name_pl`) and a portion's label
-- (`label_pl`), "" where there is none, and the English is shown instead. 0005 fills them in for the
-- USDA's foods that have one; Open Food Facts gives a packet's (`product_name_pl`).
alter table foods add column name_pl text not null default '';
alter table portions add column label_pl text not null default '';

-- A recipe's serving, and a food's of your own with no label.
update portions set label_pl = '1 porcja' where label = '1 serving';

-- The words a search matches, the Polish name's too. The index drops accents by itself (`żurek` is
-- found by `zurek`), but not Polish's ł, which Unicode doesn't take for an l with an accent: it is
-- folded here (in the view the index reads its text from, and in the triggers that keep it), and in
-- what is searched for (`Store.words`), so `maslo` finds `Masło`.
drop trigger foods_words_added;
drop trigger foods_words_removed;
drop trigger foods_words_changed;
drop table food_words;

create view food_texts as
select
	id,
	replace(replace(name, 'ł', 'l'), 'Ł', 'L') as name,
	replace(replace(brand, 'ł', 'l'), 'Ł', 'L') as brand,
	replace(replace(name_pl, 'ł', 'l'), 'Ł', 'L') as name_pl
from foods;

create virtual table food_words using fts5 (name, brand, name_pl, content = 'food_texts', content_rowid = 'id');

create trigger foods_words_added after insert on foods begin
	insert into food_words (rowid, name, brand, name_pl)
	values (new.id, replace(replace(new.name, 'ł', 'l'), 'Ł', 'L'), replace(replace(new.brand, 'ł', 'l'), 'Ł', 'L'), replace(replace(new.name_pl, 'ł', 'l'), 'Ł', 'L'));
end;

create trigger foods_words_removed after delete on foods begin
	insert into food_words (food_words, rowid, name, brand, name_pl)
	values ('delete', old.id, replace(replace(old.name, 'ł', 'l'), 'Ł', 'L'), replace(replace(old.brand, 'ł', 'l'), 'Ł', 'L'), replace(replace(old.name_pl, 'ł', 'l'), 'Ł', 'L'));
end;

create trigger foods_words_changed after update of name, brand, name_pl on foods begin
	insert into food_words (food_words, rowid, name, brand, name_pl)
	values ('delete', old.id, replace(replace(old.name, 'ł', 'l'), 'Ł', 'L'), replace(replace(old.brand, 'ł', 'l'), 'Ł', 'L'), replace(replace(old.name_pl, 'ł', 'l'), 'Ł', 'L'));
	insert into food_words (rowid, name, brand, name_pl)
	values (new.id, replace(replace(new.name, 'ł', 'l'), 'Ł', 'L'), replace(replace(new.brand, 'ł', 'l'), 'Ł', 'L'), replace(replace(new.name_pl, 'ł', 'l'), 'Ł', 'L'));
end;

insert into food_words (food_words) values ('rebuild');
