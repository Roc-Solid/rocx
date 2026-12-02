-- The trace a job is part of (D-199): the span that queued it (Trace.current!), a worker runs it in;
-- '' for none.
alter table rocx_jobs add column if not exists trace text not null default '';
