// A photo made smaller before it is sent: `<plate-photo>` around the photo page's file inputs. A
// phone's camera gives 4 to 12 MB, and Claude reads a picture no better past 1,568 pixels, so the
// browser draws it at that size as a JPEG, which also leaves behind where it was taken (its EXIF).
// The page's own handler gets the small one: the input's first `change` is stopped here, and told
// again once its file is replaced. One the browser can't draw goes as it is, and the server says
// whether it can be read. Android's half of the element is android/PlatePhoto.kt.
const longest = 1568;
const small = new WeakSet();

async function smaller(file) {
	const picture = await createImageBitmap(file, { imageOrientation: "from-image" });
	const scale = Math.min(1, longest / Math.max(picture.width, picture.height));
	const canvas = document.createElement("canvas");
	canvas.width = Math.round(picture.width * scale);
	canvas.height = Math.round(picture.height * scale);
	const pen = canvas.getContext("2d");
	// What is see-through is white in a JPEG, not black.
	pen.fillStyle = "white";
	pen.fillRect(0, 0, canvas.width, canvas.height);
	pen.drawImage(picture, 0, 0, canvas.width, canvas.height);
	picture.close();
	const blob = await new Promise((done) => canvas.toBlob(done, "image/jpeg", 0.85));
	if (!blob) throw new Error("no JPEG");
	return new File([blob], "photo.jpg", { type: "image/jpeg" });
}

addEventListener(
	"change",
	async (event) => {
		const input = event.target;
		if (!(input instanceof HTMLInputElement) || input.type !== "file" || !input.closest("plate-photo")) return;
		const file = input.files?.[0];
		if (!file || small.has(file)) return;
		event.stopImmediatePropagation();
		let kept = file;
		try {
			kept = await smaller(file);
			const files = new DataTransfer();
			files.items.add(kept);
			input.files = files.files;
		} catch {
			// As it is.
		}
		small.add(input.files[0] ?? kept);
		input.dispatchEvent(new Event("change", { bubbles: true }));
	},
	true,
);
