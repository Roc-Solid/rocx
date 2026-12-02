# email

Email for a Roc Solid app's server, as a plugin: messages over SMTP, as text or as text and HTML, to
one recipient or several, with Cc, Bcc, Reply-To and headers of the app's own. With no SMTP server
set, under `--dev` (and `--debug`, the tests'), a message is kept in the server's memory instead,
and the dev mailbox shows it, so development sends nothing. Anywhere else a server with no SMTP
server would lose every message, so it doesn't start (D-079). The package names the server
platform, so only the server's half of an app uses it.

The docs site's [Email page](https://roc-solid.github.io/ecosystem/email) is the reference: sending
from a job, several recipients and the message's other fields, the SMTP server's URL, the dev
mailbox and its paths, how it works, and the `Smtp` and `Mailbox` modules.

## Installing it

Name the package in the app's header, and list its plugin. Send from a job (packages/jobs), so a
failed send is tried again and the request doesn't wait:

```roc
# main.roc
app [program] { email: "../packages/email/main.roc", jobs: "../packages/jobs/main.roc", pf: platform "../server/platform/main.roc" }

import email.Email
import jobs.Job
import Generated/App

program = App.program({
    init!: |started| Ok({ facts: started }),
    plugins: [Job.plugin({ jobs: App.jobs }), Email.plugin({})],
})
```

The plugin reads these once, as the server starts:

| Variable | Or the option | What it is |
|---|---|---|
| `SMTP_URL` | `smtp_url! : () => Str` | Where email goes (`smtps://user:password@host`); `""`: no SMTP server, which only `--dev` and `--debug` allow |
| `MAIL_FROM` | `from : Str` | Who email is from (`Acme <hello@example.com>`); `MAIL_FROM` wins over `from`; neither: `rocx <rocx@localhost>` |

It adds no routes of the app's: under `--dev` it answers the dev mailbox's paths
(`/__rocx/mail`) before the app, and it checks the SMTP server once the server has started.

## API

```roc
Email.Message := {
    to : Str,                          # one address, or several separated by commas
    subject : Str,
    text : Str,
    html : Str ?? "",                  # "": text alone
    cc : List(Str) ?? [],              # each item one address or several, as `to`
    bcc : List(Str) ?? [],             # as `cc`; named in no header
    reply_to : Str ?? "",              # "": replies go to who it is from
    headers : List({ name : Str, value : Str }) ?? [],  # the app's own: { name: "List-Unsubscribe", value: "<https://…>" }
}
Email.send! : Email.Message => Try({}, [EmailErr(Str)])

Email.Options := {
    from : Str ?? "",                              # unless MAIL_FROM is set; "": "rocx <rocx@localhost>"
    smtp_url! : (() => Str) ?? (reads SMTP_URL),   # "": no SMTP server: --dev and --debug only
}
Email.plugin : Email.Options -> Plugin.Value(context)
```

Two more modules, which the plugin uses and an app rarely needs:

| Module | What it has |
|---|---|
| `Smtp` | `Url` (`{ tls : [Implicit, Required, Opportunistic, Never], host, port, user, password }`), `parse(text)` (an `SMTP_URL`, or what is wrong with it), `send!(url, from, to, data)` (hands a written message to the server, a `RCPT TO` each; one refused fails it all), `check!(url)` (whether the server answers) |
| `Mailbox` | The dev mailbox: `Message` (a kept message, `raw` as SMTP's DATA would carry it), `keep!(message)` (the last 100, in `Kv`), `early` (its paths, answered before the app), `respond!(request)` |

## On a phone

Nothing runs on the phone. Sending is the server's, so a phone app's pages that ask their server to
send (a sign-in link, say) send the same way a browser's do, and the dev mailbox is a page of the
dev server, read in a browser. The package has no script, `Browser.call!` or custom element, so
there is no native half to write.
