## An app that asks before it tracks (packages/consent): a banner until the reader answers, an
## analytics script (`/analytics.js`) loaded only once they allow it, a video shown only to
## those who allowed marketing, a privacy page to change the answer, and a server check
## (`/tracked`). Choices are kept on the account of whoever is signed in too (`keep: Account`), so
## they follow them to another browser; who is signed in is the `user` cookie, a stand-in for the
## app's own sign-in. Run it with `rocx dev packages/consent/example`.
app [program] { consent: "../main.roc", pf: platform "../../../server/platform/main.roc" }

import consent.ConsentServer
import Generated/App
import Privacy

program = App.program({
	init!: |started| Ok({ facts: started }),
	# A file beside where the server starts (`--database-url sqlite:<path>` puts it elsewhere).
	database: Sqlite("data/consent.db"),
	plugins: [ConsentServer.plugin(Privacy.consent)],
})
