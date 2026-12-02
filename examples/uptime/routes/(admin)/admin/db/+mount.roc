import admin.Tables

## /admin/db: packages/admin's tables admin, a route tree mounted here (D-167), where monitors are
## added, edited and deleted (the database's checks, in migrations/0001_uptime.sql, refuse what
## doesn't make sense, and the form shows why). Only with the admin's session (this group's
## middleware).
mount = Tables.mount({
	title: "Status",
	back: { label: "Status admin", href: "/admin" },
	access: |_| Edit,
	tables: [
		{
			name: "monitors",
			list: ["id", "name", "url", "method", "expected_status", "interval_s", "group_name", "paused"],
			search: ["name", "url"],
			ordering: ["group_name", "id"],
			read_only: ["streak", "next_check_at", "created_at"],
			labels: [{ name: "url", value: "URL" }, { name: "expected_status", value: "Expected status" }, { name: "interval_s", value: "Every (seconds)" }, { name: "timeout_ms", value: "Timeout (ms)" }, { name: "threshold", value: "Failures before an incident" }, { name: "group_name", value: "Group" }],
		},
		{ name: "incidents", list: ["id", "monitor_id", "title", "opened_at", "closed_at"], search: ["title"], ordering: ["-opened_at"] },
		{ name: "incident_updates", list: ["id", "incident_id", "at", "state", "author"], search: ["body"], ordering: ["-at"], widgets: [{ name: "body", value: LongText }] },
		{ name: "subscribers", list: ["id", "email", "created_at"], search: ["email"], read_only: ["token", "created_at"] },
		{ name: "checks", list: ["id", "monitor_id", "at", "up", "status", "latency_ms", "error"], ordering: ["-at"], create: Bool.False, read_only: ["monitor_id", "at", "up", "status", "latency_ms", "error"] },
		{ name: "daily", list: ["monitor_id", "day", "checks", "up"], ordering: ["-day"], create: Bool.False },
	],
})
