import admin.Jobs
Route_StaffAdminJobsMount := [].{
## /admin/jobs: packages/admin's jobs console, a route tree mounted here (D-167), behind this
## group's middleware (members only).
mount = Jobs.mount({})
}

# rocx: generated from ../routes/(staff)/admin/jobs/+mount.roc: edit that file, not this one. Line N here is line N there.
