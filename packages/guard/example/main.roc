## An app that uses packages/guard: security headers and a body limit on every request, and a
## limit on /api and on the login route. The middleware is the package's own
## (`import guard.Guard`); `rocx dev` runs it, as any app.
app [program] { guard: "../main.roc", pf: platform "../../../server/platform/main.roc" }

import Generated/App

## Every request: routes/+middleware.roc's, then each directory's on the way to its route.
program = App.program({
	init!: |started| Ok({ facts: started }),
})
