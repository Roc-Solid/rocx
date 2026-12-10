## Written by rocx build from routes/(staff)/admin/jobs/+mount.roc: where the app mounts this tree, and what
## it gives it (its `mount`), for the tree's endpoints. The server's alone. Edit that file, not this one.
import ../Route_StaffAdminJobsMount

Mount := [].{
	## Where the app mounts the tree.
	path : Str
	path = "/admin/jobs"

	## What routes/(staff)/admin/jobs/+mount.roc gives the tree (its `mount`).
	config = Route_StaffAdminJobsMount.mount
}

# rocx: generated from the routes: rocx build writes it.
