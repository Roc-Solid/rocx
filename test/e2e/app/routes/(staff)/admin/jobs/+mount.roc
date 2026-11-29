import admin.Jobs

## /admin/jobs: packages/admin's jobs console, a route tree mounted here (D-167), behind this
## group's middleware (members only).
mount = Jobs.mount({})
