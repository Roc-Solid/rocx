# push

Web Push notifications for Roc Solid apps, as a plugin. A page asks the user's permission and
subscribes; the server keeps the subscription; later the server sends a notification, and the
browser shows it even with every tab of the site closed. Subscriptions are kept in the app's
database, Postgres or SQLite. Each message is encrypted for its browser (RFC 8291) and signed for
its push service (VAPID, RFC 8292), with the server platform's `P256` and `AesGcm` (D-080).

The docs site's [Push page](https://roc-solid.github.io/ecosystem/push) is the reference: the
example app file by file, `<PushButton>` and its states, a notification and its options, sending and
what each answer means, how it works, the modules, safety, and what is tested.

## Installing it

Name the package in the app's header and list its plugin, with the jobs plugin (`packages/jobs`),
whose workers run the `push.deliver` job. It needs a database: an app that names none has SQLite's
`data/app.db`.

```roc
app [program] { jobs: "…/packages/jobs/main.roc", pf: platform "…/server/platform/main.roc", push: "…/packages/push/main.roc" }

import jobs.Job
import push.Push
import Generated/App

program = App.program({
	# …
	plugins: [Job.plugin({ jobs: App.jobs }), Push.plugin({})],
})
```

The endpoints are the app's own route files (D-116), each calling its handler, in `routes/push/`
where `<PushButton api="/push">` looks. The second argument is whose a subscription is: the app's
id for the user, or `""` for a visitor.

```roc
# routes/push/key/+server.roc: GET /push/key, the public key
import push.Push

respond! = |{ request, .. }| Push.key_route!(request)
```

```roc
# routes/push/subscribe/+server.roc: POST /push/subscribe, a visitor's subscription ("")
import push.Push

respond! = |{ request, .. }| Push.subscribe_route!(request, "")
```

`routes/push/unsubscribe/+server.roc` is the same, with `Push.unsubscribe_route!`. Then a button,
on any page:

```roc
import push.PushButton

<PushButton api="/push" />
```

The plugin reads the VAPID keys as the server starts, unless its option gives them (D-177). Under
`rocx dev` none are needed at first: the server makes a pair for the run and logs the two lines
that keep it in `.env`. A deployed server needs all three, and `/__rocx/push/keys` on a dev server
answers a new pair.

| Variables | Or the option | What they are |
|---|---|---|
| `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY`, `VAPID_SUBJECT` | `keys! : {} => { public_key : Str, private_key : Str, subject : Str }` | The pair, in base64url, and the contact push services are given (`mailto:` and an address, or an `https:` URL): `Push.plugin({ keys!: \|{}\| Vault.vapid_keys!({}) })` |

`example/` is a small app with every step.

## API

On the server platform (`packages/jobs` too); the browser's half doesn't see these. `owner` is the
app's id for a user, as text, or `""` for a visitor.

| Module | What it has |
|---|---|
| `Push` | `plugin({})`, the plugin. `key_route!(request)`, `subscribe_route!(request, owner)`, `unsubscribe_route!(request, owner)`: the endpoints, for the app's route files. `subscribe!(body, owner)`: saves a subscription the page posted, if its endpoint is at a browser's push service (`Invalid(why)` if not). `unsubscribe!(endpoint, owner)`. `notify!(owner, notification, options)` and `broadcast!(notification, options)`: queue a `deliver` job per subscription, and answer how many. `public_key!` and `keys!` (from the environment; under `--dev` without keys, the pair the run made, kept in `Kv`). `deliver`: the job (`push.deliver`, 5 attempts, a minute each). `send!(keys, subscription, data, options)`: one attempt, encrypted (`P256.ecdh!`, `AesGcm.seal_with_nonce!`) and signed (`P256.sign!`), and what the push service's answer means |
| `PushStore` | The `push_subscriptions` table: `save!` (one row per endpoint; subscribing again updates it), `remove!`, `remove_id!`, `find!`, `of_owner!`, `everyone!`, `delivered!`, `refused!`. Each statement runs on Postgres and SQLite; `delivered!` asks `Db.backend!` which to run |

## On a phone

Only a browser has a half so far. `<PushButton>` calls `push.subscribe` and `push.unsubscribe` with
`Browser.call!`, which `static/push.js` answers in a browser. On Android and iOS no native half
answers them (APNs and FCM would be theirs: `native/DESIGN.md`), so a tap does nothing and fails
nothing: the engine logs that the push plugin has no native half on this platform, and the button
stays as it was. Sending is the server's, so `notify!` and `broadcast!` still reach the browsers
that subscribed; a phone's app gets no notifications yet.

`PROPOSALS.md` says what it waits on.
