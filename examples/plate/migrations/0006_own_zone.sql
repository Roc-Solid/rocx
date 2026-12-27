-- The time zone the first device to open the diary is in (`Store.settle_zone!`): empty until one has. A
-- profile was in UTC until its owner said another.
update profile set timezone = '' where timezone = 'UTC';
