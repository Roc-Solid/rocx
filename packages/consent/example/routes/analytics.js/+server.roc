import pf.Server

## GET /analytics.js: a stand-in for a third party's analytics script, saying what it would do where
## a test can see it. It keeps an id on the device (a cookie and a `localStorage` key, both named
## `acme_…`), as such scripts do, and marks the page as counted. The layout loads it only once the
## reader allows analytics (`<ConsentScript>`).
respond! = |_| Server.response({ type: "text/javascript", body: Text(script) })

script : Str
script =
	\\document.cookie = "acme_id=visitor-1; path=/; max-age=86400";
	\\localStorage.setItem("acme_seen", String(Date.now()));
	\\document.documentElement.dataset.counted = "yes";
