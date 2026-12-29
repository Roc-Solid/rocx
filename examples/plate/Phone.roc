import pf.Env
import pf.Server

## Plate's Android app: the same diary with the phone's own views (rocx's native half), built by
## `just plate-release` beside the server and served by it, the APK to install and its updates over
## the air (`static/android/`, `static/updates/`, neither in git).
Phone := [].{

	## Whether a request is the app's, not a browser's: rocx's phone half names itself so.
	in_app : Server.Request -> Bool
	in_app = |request| (Server.header(request, "user-agent") ?? "").starts_with("rocx-native")

	## Whether a request is from a browser on Android, where the app could be: they all say so.
	on_android : Server.Request -> Bool
	on_android = |request| !Phone.in_app(request) and (Server.header(request, "user-agent") ?? "").contains("Android")

	## The address the newest APK is always at, for good: printed codes and installed apps have it.
	path : Str
	path = "/phone/android"

	## The release this server is (`PLATE_RELEASE`, set where it is deployed), or `None` for one with no
	## APK beside it: under `rocx dev`, say.
	release! : () => Try(Str, [None])
	release! = ||
		match Env.var!("PLATE_RELEASE") {
			Ok(named) if !named.is_empty() => Ok(named)
			_ => Err(None)
		}

	## The APK a release was built with: its address is another with each release, so nothing between
	## (a CDN keeps an .apk by its address) answers with an older one.
	file : Str -> Str
	file = |release| "/android/plate.apk?v=${release}"
}
