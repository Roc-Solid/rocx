package plate.phone

import android.content.Intent
import android.speech.RecognizerIntent
import dev.rocx.phone.Element
import dev.rocx.phone.ElementHalf
import dev.rocx.phone.Phone

// `<plate-voice>` on Android, as static/voice.js is in a browser: the microphone's button opens the
// phone's own speech dialog, in the page's language, which listens and answers with the words. The
// dialog has the microphone, so the app asks for no permission.
object PlateVoice : ElementHalf("plate-voice") {
    override fun event(element: Element, name: String, target: Element, value: String) {
        if (name != "click" || target.closest("button") == null) return
        val language = if (element.closest("html")?.attr("lang") == "pl") "pl-PL" else "en-US"
        val ask = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE, language)
            .putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
        val opened = Phone.ask(element.activity, ask) { done, answer ->
            val words = answer?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()?.trim().orEmpty()
            if (done && words.isNotEmpty()) element.tell("heard", words) else element.tell("unheard", "silence")
        }
        // A phone with no speech recognition.
        if (!opened) element.tell("unheard", "none")
    }
}
