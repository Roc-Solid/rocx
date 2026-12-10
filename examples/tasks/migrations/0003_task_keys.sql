-- Each task's key: a name the browser gives a task it adds (a UUID), so the row the list shows at
-- once, a guess, is the server's row once that is read again, not another fading in (D-181). A
-- task added by a plain form gets one from the server; the tasks from before keys get their id's.
-- A key is a list's own: an add sent twice with the same key adds the task once.
alter table tasks add column key text not null default '';

update tasks set key = 'task-' || id where key = '';

create unique index tasks_by_key on tasks (list_id, key);
