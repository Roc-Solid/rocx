Job := { allowed : Set(List(Str)) ?? Set.from_list([["ls"]]), name : Str }

audit = Job.{ name: "audit" }
backup = Job.{ name: "backup" }
bench = Job.{ name: "bench" }
build = Job.{ name: "build" }
check = Job.{ name: "check" }
clean = Job.{ name: "clean" }
deploy = Job.{ name: "deploy" }
docs = Job.{ name: "docs" }
fetch = Job.{ name: "fetch" }
format = Job.{ name: "format" }
install = Job.{ name: "install" }
lint = Job.{ name: "lint" }
migrate = Job.{ name: "migrate" }
notify = Job.{ name: "notify" }
publish = Job.{ name: "publish" }
release = Job.{ name: "release" }
report = Job.{ name: "report" }
rollback = Job.{ name: "rollback" }
seed = Job.{ name: "seed" }
serve = Job.{ name: "serve" }
sync = Job.{ name: "sync" }
test_all = Job.{ name: "test_all" }
update = Job.{ name: "update" }
upload = Job.{ name: "upload" }

main! = |_args| {
	echo!("${audit.name} ${audit.allowed.len().to_str()}\n")
	echo!("${backup.name} ${backup.allowed.len().to_str()}\n")
	echo!("${bench.name} ${bench.allowed.len().to_str()}\n")
	echo!("${build.name} ${build.allowed.len().to_str()}\n")
	echo!("${check.name} ${check.allowed.len().to_str()}\n")
	echo!("${clean.name} ${clean.allowed.len().to_str()}\n")
	echo!("${deploy.name} ${deploy.allowed.len().to_str()}\n")
	echo!("${docs.name} ${docs.allowed.len().to_str()}\n")
	echo!("${fetch.name} ${fetch.allowed.len().to_str()}\n")
	echo!("${format.name} ${format.allowed.len().to_str()}\n")
	echo!("${install.name} ${install.allowed.len().to_str()}\n")
	echo!("${lint.name} ${lint.allowed.len().to_str()}\n")
	echo!("${migrate.name} ${migrate.allowed.len().to_str()}\n")
	echo!("${notify.name} ${notify.allowed.len().to_str()}\n")
	echo!("${publish.name} ${publish.allowed.len().to_str()}\n")
	echo!("${release.name} ${release.allowed.len().to_str()}\n")
	echo!("${report.name} ${report.allowed.len().to_str()}\n")
	echo!("${rollback.name} ${rollback.allowed.len().to_str()}\n")
	echo!("${seed.name} ${seed.allowed.len().to_str()}\n")
	echo!("${serve.name} ${serve.allowed.len().to_str()}\n")
	echo!("${sync.name} ${sync.allowed.len().to_str()}\n")
	echo!("${test_all.name} ${test_all.allowed.len().to_str()}\n")
	echo!("${update.name} ${update.allowed.len().to_str()}\n")
	echo!("${upload.name} ${upload.allowed.len().to_str()}\n")
	Ok({})
}
