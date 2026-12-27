package plate.phone

import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.util.Log
import dev.rocx.phone.Element
import dev.rocx.phone.ElementHalf
import dev.rocx.phone.Phone
import dev.rocx.phone.Rocx
import java.io.File
import java.util.concurrent.Executors

// `<plate-photo>` on Android, as static/photo.js is in a browser: the photo just taken or picked is made
// smaller where the app keeps its copy, before it is sent. A camera's 12 MP is far past what Claude
// reads (1,568 pixels on the longer side), and drawing it anew turns it the way it was held and leaves
// behind where it was taken (its EXIF). The small one takes the file's place at once, whole, so a photo
// sent meanwhile is one or the other.
object PlatePhoto : ElementHalf("plate-photo") {
    private const val LONGEST = 1568
    private val worker = Executors.newSingleThreadExecutor()

    override fun event(element: Element, name: String, target: Element, value: String) {
        if (name != "change") return
        for (photo in Phone.files(value)) worker.execute { shrink(photo.file) }
    }

    private fun shrink(file: File) {
        val small = File(file.parentFile, "${file.name}.small")
        try {
            val picture = ImageDecoder.decodeBitmap(ImageDecoder.createSource(file)) { decoder, info, _ ->
                val scale = LONGEST.toFloat() / maxOf(info.size.width, info.size.height)
                if (scale < 1) decoder.setTargetSize((info.size.width * scale).toInt().coerceAtLeast(1), (info.size.height * scale).toInt().coerceAtLeast(1))
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            }
            small.outputStream().use { picture.compress(Bitmap.CompressFormat.JPEG, 85, it) }
            picture.recycle()
            if (!small.renameTo(file)) small.delete()
        } catch (failure: Exception) {
            // As it is: the server says whether it can be read.
            small.delete()
            Rocx.say(Log.WARN, "plate-photo: the photo wasn't made smaller: ${failure.message}")
        }
    }
}
