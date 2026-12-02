# consent

Asking before an app tracks people, for Roc Solid apps. A banner asks until the reader answers.
The answer is kept in a cookie, and optionally on their account too, so it follows them to every
browser they sign in on. Third-party scripts (product analytics, session replay, ad pixels, a chat
widget) load only once their purpose is granted, and are taken back when it isn't any more.

The docs site's [Consent page](https://roc-solid.github.io/ecosystem/consent) is the reference.

## When an app needs it

When a page runs something that stores or reads from the visitor's device for a purpose the app
doesn't need to work: posthog-js (session replay), an ad pixel, an embed that follows its viewers.
That is what the ePrivacy rule (art. 5(3)) asks consent for. Its session cookie and Stripe's
hosted Checkout are needed to work, and are never asked about.

packages/posthog's server-side tracking usually needs no banner: it sets no cookie and runs no
script in the page, and an unknown visitor is a hash that changes every day. Two cautions:

- It is still personal data under GDPR. The app needs a privacy notice that says what it counts,
  and a legal basis (legitimate interest is the usual one for analytics).
- The EDPB's Guidelines 2/2023 read art. 5(3) broadly, to cover some identifiers built from what a
  browser sends; that reading isn't settled. Tracking a signed-in person by their id is safest
  behind `ConsentServer.choice!`: at least, stop tying events to someone who said no.

This is a reading of the EU's rules, not legal advice.

## What it gets right

- Nothing said is no: a purpose is granted only once someone granted it.
- The banner works without a script: its buttons post a form, and the page comes back without it.
- No flash: the server knows the answer as it renders, so a page that needs no banner never shows
  one.
- Refusing is as easy as allowing: the buttons look the same, and "Privacy settings" opens the
  banner again. A refusal removes what the scripts kept and, if one already ran on the page, loads
  the page again without it.
- An answer holds for `max_age_days`, and only under the question's `version`: raise it when what a
  purpose covers changes, and everyone is asked again.
- With `keep: Account`, the latest answer wins: someone who says no on their phone has said no on
  their laptop too.

## Installing it

1. Name the package in the app's header (`main.roc`). The app must be on the server platform:

   ```roc
   app [program] { consent: "../packages/consent/main.roc", pf: platform "../server/platform/main.roc" }
   ```

2. Say what the app asks about, once, in a module of its own:

   ```roc
   # Privacy.roc
   import consent.Consent

   Privacy := [].{
       consent : Consent.Config
       consent = { purposes: [Analytics, Marketing], version: 1, keep: Cookie, max_age_days: 182 }
   }
   ```

3. List the plugin. `keep: Cookie` keeps answers in the browser alone. `keep: Account` keeps them on
   the signed-in person's account too, in the plugin's table, so the app needs a database:

   ```roc
   program = App.program({ …, plugins: [ConsentServer.plugin(Privacy.consent)] })
   ```

4. A route for the answers, behind the middleware that knows who is signed in:

   ```roc
   # routes/api/consent/+server.roc
   get! : { request : Server.Request, params : {}, context : Middlewares.Context } => Try(Consent.State, Endpoint.Refusal)
   get! = |{ request, context, .. }| Ok(ConsentServer.state!(Privacy.consent, request, context.user))

   post! : { request : Server.Request, params : {}, context : Middlewares.Context, body : Consent.Answer } => Try(Server.Response, Endpoint.Refusal)
   post! = |{ request, context, body, .. }| Ok(ConsentServer.choose_route!(Privacy.consent, request, context.user, body))
   ```

   Don't put it at `routes/consent/`: rocx names that route's module `ConsentServer`, the package's
   module's name (TODO.md).

5. The store, the banner and the scripts in the root layout:

   ```roc
   consent = Consented.store!({ state: Api.get_api_consent({}).read!(), endpoint: Api.post_api_consent({}) })
   { reopen!, .. } = consent
   <ConsentContext value={consent}>
       …
       <button type="button" on:click={|| reopen!()}>Privacy settings</button>
       <ConsentScript purpose={Analytics} src="/analytics.js" forget={["ph_"]} />
       <ConsentBanner title="Cookies" action={Endpoint.url_of(Api.post_api_consent({}))} accept="Allow all" reject="Only necessary">
           We'd like to count visits to make the app better. <a href="/privacy">More</a>
       </ConsentBanner>
   </ConsentContext>
   ```

`example/` does all five steps, with `keep: Account`.

| Variable | What it is |
|---|---|
| `CONSENT_COOKIE_DOMAIN` | The domain the `consent` cookie is sent to, its subdomains too (`example.com`); unset, this host alone |

## API

`Consent` is plain Roc, for both halves of an app:

| Name | What it is |
|---|---|
| `Purpose : [Analytics, Marketing, Preferences]` | what an app may ask about |
| `Choice : [Unasked, Granted, Denied]` | one purpose as someone left it; `Unasked` is no |
| `Config : { purposes, version, keep, max_age_days }` | what an app asks; `keep` is `Cookie` or `Account` |
| `State`, `Answer` | what a page is told as it renders, and what it posts back |
| `choice(state, purpose)`, `granted(state, purpose)`, `asking(state)` | a purpose's choice, whether it is granted, whether a page should ask |
| `summary(state)` | which answer holds: `All`, `None`, `Picked`, or `Unasked` while a purpose is unanswered |

`ConsentServer` is the server's half:

| Name | What it does |
|---|---|
| `plugin(config)` | the plugin: `static/consent.js`, and with `keep: Account` the `consent_choices` table |
| `state!(config, request, who)` | the app's GET: what still holds for this reader |
| `choose_route!(config, request, who, answer)` | the app's POST: keeps the answer; a form's post goes back to its page, the page's gets a 204 |
| `granted!(config, request, who, purpose)`, `choice!(…)` | what a middleware asks before it tracks from the server |
| `account_choice!(config, who, purpose)` | what `who` left a purpose as on their account, with no request: for a job or a schedule that counts something a person did; `Unasked` for `Nobody` or `keep: Cookie`, `Err(ConsentErr(why))` when the database can't say |
| `forget!(who)` | forgets an account's answer, for an account that is deleted |

`who` is `User(id)`, the app's id for whoever is signed in, or `Nobody` (the union packages/guard,
posthog, push and flags take too).

The components, which `rocx build` copies into the app:

| Component | What it does |
|---|---|
| `Consented` | `store!({ state, endpoint })`, the store a layout gives `<ConsentContext>`; and `<Consented purpose fallback>`, what only those who granted the purpose see (an embedded video) |
| `ConsentBanner` | the banner: `title`, the app's words as its children, then the answers; shown while a purpose is unanswered or the reader opened it again |
| `ConsentChoices` | the answers alone, a form that works without a script: allow all, allow none, and a box for each purpose when there are several; the answer that holds is pressed (`aria-pressed`); for a privacy page |
| `ConsentScript` | a script loaded once `purpose` is granted (`src`); when it isn't, the cookies and storage keys starting with one of `forget` are removed |

The banner's look uses the page's colours (`Canvas`, `CanvasText`). Its styles are defaults with no
weight (every selector in `:where(…)`), so any rule of the app's wins. From a scoped `<style>`,
`:global` reaches the package's markup:

```css
:global(.consent-banner) { border-radius: 0.25rem; background: var(--card); }
:global(.consent-buttons button[aria-pressed="true"]) { background: var(--ink); color: var(--paper); }
```

Its classes are `consent-banner`, `consent-choices` and `consent-buttons`.

## On a phone

| Target | What happens |
|---|---|
| A browser | the banner asks; `static/consent.js` loads and forgets the scripts |
| Android, iOS | not tried on a phone yet. The banner and `<Consented>` are markup the phone draws from the same state. `<ConsentScript>` does nothing, since a phone runs no page scripts (`consent.load` and `consent.forget` have no native half, and a call with none does nothing) |

## Tested

`example/test/consent.test.mjs`: the banner over HTTP (a form posted without a script, the cookie's
attributes, answers that aren't one, a `Referer` from another site, an old version), the account's
answer following the person and the latest one holding, and in Chromium and Gecko the script loaded
once allowed and taken back from the settings. `Consent.roc`'s and `ConsentServer.roc`'s `expect`s
cover the cookie, expiry and versions.
