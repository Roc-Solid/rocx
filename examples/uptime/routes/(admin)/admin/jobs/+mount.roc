import admin.Jobs

## /admin/jobs: packages/admin's jobs console, the queue of the jobs plugin, with a link back to the
## status admin. Only with the admin's session (this group's middleware).
mount = Jobs.mount({ back: { label: "Status admin", href: "/admin" } })
