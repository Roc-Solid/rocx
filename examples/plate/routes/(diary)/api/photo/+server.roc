import pf.Server
import pf.Endpoint
import ../../../../Accounts
import ../../../../I18n
import ../../../../Photo
import ../../../../Plate
import ../../../../Store

## GET /api/photo: whether the server can have a photo estimated, today, and the meal the time of day
## suggests.
get! : { request : Server.Request, params : {}, context : Accounts.Person } => Try(Plate.Camera, Endpoint.Refusal)
get! = |{ context, .. }| Ok({ on: Photo.on!(), today: Store.today!(context.id)?, meal: Store.meal_now!(context.id)? })

## POST /api/photo: what is on a photo (a form with the file, `photo`, and maybe a `note` about it),
## as Claude estimates it (`Photo.estimate!`). Nothing is logged yet, and the photo isn't kept: the
## page shows the estimate, and posts what is left of it to `/api/estimate`.
post! : { request : Server.Request, params : {}, context : Accounts.Person, body : { photo : Str, note : Str } } => Try(Plate.Estimate, Endpoint.Refusal)
post! = |{ request, body, .. }| {
	# The page has two inputs of the same name, the camera's and the gallery's; one is empty.
	sent = Server.files(request).keep_if(|file| file.field == "photo" and !file.bytes.is_empty()).first()
	match sent {
		_ if !Photo.on!() => Err(I18n.refused("photo", "photo-off"))
		Err(ListWasEmpty) => Err(I18n.refused("photo", "photo-none"))
		Ok(photo) if photo.bytes.len() > Photo.most => Err(I18n.refused("photo", "photo-large"))
		Ok(photo) =>
			match Photo.kind(photo.bytes) {
				Err(NotAPhoto) => Err(I18n.refused("photo", "photo-kind"))
				Ok(mime) =>
					Photo.estimate!(I18n.language(I18n.of_request(request)), { data: photo.bytes, mime, note: body.note.trim() })
						.map_err(|Failed| I18n.refused("photo", "photo-failed"))
			}
	}
}
