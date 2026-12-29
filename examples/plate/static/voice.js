// Speech as text: `<plate-voice>` around the voice page's microphone. The browser does it (the Web
// Speech API: Chrome, Edge and Safari; Firefox has none), in the page's language. The page hears how
// it goes by events on the element, its `value` what they say: `hearing` ("yes" as it listens, "" as
// it stops), `words` (what it has so far), `heard` (what was said, once it is done) and `unheard`
// (why there is nothing: "none", "denied", "silence" or "failed"). Android's half of the element is
// android/PlateVoice.kt.
let listening;

function tell(element, name, value) {
	element.value = value;
	element.dispatchEvent(new Event(name));
}

function listen(element) {
	const Recognition = window.SpeechRecognition ?? window.webkitSpeechRecognition;
	if (!Recognition) return tell(element, "unheard", "none");
	const recognition = new Recognition();
	let words = "";
	let why = "silence";
	recognition.lang = document.documentElement.lang === "pl" ? "pl-PL" : "en-US";
	recognition.interimResults = true;
	recognition.onresult = (event) => {
		words = Array.from(event.results, (result) => result[0].transcript).join(" ").replace(/\s+/g, " ").trim();
		tell(element, "words", words);
	};
	recognition.onerror = ({ error }) => {
		if (error === "not-allowed" || error === "service-not-allowed") why = "denied";
		else if (error !== "no-speech" && error !== "aborted") why = "failed";
	};
	// Always last, whether it heard anything or failed.
	recognition.onend = () => {
		listening = undefined;
		tell(element, "hearing", "");
		if (words) tell(element, "heard", words);
		else tell(element, "unheard", why);
	};
	try {
		recognition.start();
	} catch {
		return tell(element, "unheard", "failed");
	}
	listening = recognition;
	tell(element, "hearing", "yes");
}

addEventListener("click", (event) => {
	const element = event.target instanceof Element && event.target.closest("button") && event.target.closest("plate-voice");
	if (!element) return;
	// Pressed again: that was all.
	if (listening) listening.stop();
	else listen(element);
});
